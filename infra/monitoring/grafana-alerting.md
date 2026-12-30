# Monitoring with Argo CD

Monitoring is installed from the Argo CD Applications in
`infra/gitops/argocd/`. The chart versions are pinned there, and the values
files in this directory are the Git-managed configuration. Do not install or
upgrade these releases separately with `helm upgrade`.

The applications deploy kube-prometheus-stack, Loki, and Grafana Alloy. Alloy
replaces Promtail and collects container logs from the `uat`, `prod`, and
`monitoring` namespaces.

## One-time setup

Before the first monitoring sync:

1. Add the private Git repository credentials to Argo CD if they are not
   already configured. The monitoring Applications read their values files
   from the same Git repository.
2. Create these parameters in AWS Systems Manager Parameter Store in
   `ap-southeast-1`:

   | Parameter | Type | Value |
   | --- | --- | --- |
   | `/taskpulse/monitoring/grafana_admin_user` | `String` | Grafana admin username |
   | `/taskpulse/monitoring/grafana_admin_password` | `SecureString` | Strong, unique password |
   | `/taskpulse/monitoring/discord_webhook_url` | `SecureString` | Discord webhook URL |

   Use the AWS Console or another secure input method; do not put values in Git,
   command history, or shell arguments. The EC2 instance profile already has
   read access under `/taskpulse/*`. ESO creates `grafana-admin` and
   `grafana-discord` Secrets in the `monitoring` namespace.
3. Wait for the cluster Application to sync before expecting the External
   Secrets to become Ready.

Check application and secret status without printing secret contents:

```bash
kubectl -n argocd get applications
kubectl -n monitoring get externalsecrets
kubectl -n monitoring get secrets grafana-admin grafana-discord
kubectl -n monitoring get pods
```

## Restricted admin access

The GitOps cluster manifests define Grafana, Argo CD and Jenkins Ingresses for
the separate `nginx-admin` controller. Its HTTPS LoadBalancer listens on port
8443; the existing public controller continues to serve the application on
ports 80 and 443. The services are not exposed through the public controller.

Before deploying, allow TCP 8443 in the EC2 security group **only** from the
administrator's public IP with a `/32` CIDR. Do not allow direct access to
Jenkins on port 8080 or to the controllers' NodePorts. AWS security group
rules are additive, so remove any broader rules that would bypass the
restriction. An IP address restriction is not a replacement for authentication.

Create DNS-only A records for `grafana.cltdev.xyz`, `argocd.cltdev.xyz` and
`jenkins.cltdev.xyz`, pointing to the EC2 public or Elastic IP. If the IP
changes, update the records. Cloudflare proxying changes the source addresses
seen by the security group and is not part of this setup. Keep public port 80
working: cert-manager's existing HTTP-01 solver uses the public `nginx`
controller to issue and renew the certificates.

Run the Ansible bootstrap playbook after reviewing its other roles and required
variables. It installs the additional controller and creates the Jenkins
EndpointSlice. By default the Jenkins backend address comes from the managed
host's `ansible_default_ipv4.address`; override `jenkins_backend_ipv4` in
Ansible group variables if Jenkins uses a different **private IPv4 address**.
Rerun the playbook after changing that address. Jenkins must listen on that
address at port 8080. The Kubernetes Service and Ingresses are managed by the
cluster Argo CD Application, which tracks `main`; the controller and EndpointSlice
are managed by Ansible.

The monitoring Application also tracks `main`. Updating its Grafana root URL
causes Grafana to roll out; persistence is currently disabled, so dashboards or
other state created only through its UI may be lost. Back up or provision any
needed state before syncing. The configured root URL also points to the new
hostname even when accessing Grafana through a port-forward.

After DNS, the security group, Ansible and Argo CD are ready, check:

```bash
kubectl -n ingress-nginx-admin get pods,svc
kubectl -n cicd get svc jenkins-host
kubectl -n cicd get endpointslice jenkins-host
kubectl -n monitoring get ingress,certificate
kubectl -n argocd get ingress,certificate
kubectl -n cicd get ingress,certificate
```

Confirm certificates are Ready, each hostname on public port 443 does **not**
reach its admin application, and an external IP outside the allowlist cannot
connect to port 8443. From an allowed IP, sign in at:

- `https://grafana.cltdev.xyz:8443`
- `https://argocd.cltdev.xyz:8443`
- `https://jenkins.cltdev.xyz:8443`

Set the Jenkins URL in **Manage Jenkins → System** to
`https://jenkins.cltdev.xyz:8443/` so its generated links match the proxy.
Grafana's root URL is configured in `prometheus-values.yaml`. This setup is for
browser access; Argo CD CLI gRPC access is not configured.

For local administration without the admin Ingress, use a temporary
port-forward:

```bash
kubectl -n monitoring port-forward svc/prometheus-grafana 3000:80
```

Open `http://127.0.0.1:3000` and sign in with the values stored in Parameter
Store. The Prometheus datasource, Loki datasource, Discord contact point,
notification policy, and alert rules are provisioned from
`prometheus-values.yaml`.

## Alerts and logs

The `PodNotReady`, `PodCrashLoop`, `NodeMemoryHigh`, and `NodeDiskHigh`
Grafana-managed rules are provisioned in `prometheus-values.yaml`.

`NodeDiskHigh` fires when the root filesystem is more than 75% full for five
minutes, before kubelet image garbage collection starts at its default 85%. The
message names the node by its `instance` label (`<node IP>:9100`). To find what
is using the space, run on the host:

```bash
df -h /
docker system df
sudo du -sh /var/lib/docker /var/lib/rancher/k3s
```

Confirm the rules and Discord
contact point in Grafana under **Alerting**. To test delivery, create a
temporary Grafana-managed test rule with query `vector(1)`, condition `IS ABOVE
0`, and pending period `0s`; confirm the Discord message and then delete the
temporary rule.

Prometheus currently collects Kubernetes and node metrics. The TaskPulse
services do not yet expose `/metrics` or have ServiceMonitor/PodMonitor
resources, so application-level latency and error-rate metrics are not
available yet.

Use **Explore → Loki** and a query such as `{namespace="uat"}` to inspect
container logs. For troubleshooting:

```bash
kubectl -n monitoring get pods,services
kubectl -n monitoring logs daemonset/alloy
kubectl -n monitoring logs statefulset/loki
kubectl -n uat get networkpolicy
kubectl -n prod get networkpolicy
```

The namespace policies allow monitoring traffic to scrape application pods.
If an ExternalSecret is not Ready, check the `ClusterSecretStore`, parameter
names/types, AWS region, and EC2 instance profile permissions. Never print or
commit the generated Secret values.
