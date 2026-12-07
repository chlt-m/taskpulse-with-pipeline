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

## Access Grafana

Keep Grafana private. Do not open its port in the EC2 security group or create
an unauthenticated public Ingress. For local administration, use a temporary
port-forward:

```bash
kubectl -n monitoring port-forward svc/prometheus-grafana 3000:80
```

Open `http://127.0.0.1:3000` and sign in with the values stored in Parameter
Store. The Prometheus datasource, Loki datasource, Discord contact point,
notification policy, and alert rules are provisioned from
`prometheus-values.yaml`.

## Alerts and logs

The `PodNotReady`, `PodCrashLoop`, and `NodeMemoryHigh` Grafana-managed rules
are provisioned in `prometheus-values.yaml`. Confirm the rules and Discord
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
