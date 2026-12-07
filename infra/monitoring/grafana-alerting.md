# Prometheus, Loki, Grafana and Discord alerts

The values are sized for the single-node k3s lab host. Install the charts only
after Ansible has created the `monitoring` namespace and installed Helm.

## Install

Create Grafana credentials outside Git. Export local files from your password
manager, keep them outside the repository with mode `0600`, and remove them after
creating the Kubernetes Secrets:

```bash
kubectl -n monitoring create secret generic grafana-admin \
  --from-file=admin-user=/secure/path/grafana-admin-user \
  --from-file=admin-password=/secure/path/grafana-admin-password
kubectl -n monitoring create secret generic grafana-discord \
  --from-file=DISCORD_WEBHOOK_URL=/secure/path/discord-webhook
```

Add the chart repositories and install Loki before Promtail and Prometheus:

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update

helm upgrade --install loki grafana/loki \
  --namespace monitoring \
  --values infra/monitoring/loki-values.yaml \
  --wait
helm upgrade --install promtail grafana/promtail \
  --namespace monitoring \
  --values infra/monitoring/promtail-values.yaml \
  --wait
helm upgrade --install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --values infra/monitoring/prometheus-values.yaml \
  --wait
```

Grafana is available inside the cluster through `prometheus-grafana` in the
`monitoring` namespace. For local administration, use a temporary port-forward:

```bash
kubectl -n monitoring port-forward svc/prometheus-grafana 3000:80
```

Open `http://127.0.0.1:3000`. The Discord contact point and default notification
policy are provisioned from `prometheus-values.yaml`; Grafana reads the webhook
from the `grafana-discord` Secret as `DISCORD_WEBHOOK_URL`. Confirm the contact
point under **Alerting → Contact points**. Never put the webhook URL in the
values file or Git.

The Loki datasource is provisioned by the Prometheus values at
`http://loki.monitoring.svc.cluster.local:3100`. Verify it under
**Connections → Data sources** and use **Explore → Loki** to inspect pod logs.

## Alert rules

Create Grafana-managed alert rules with the Prometheus datasource. Scope the
pod alerts to `uat`, `prod`, and `monitoring` so platform and application
failures are included.

| Rule | PromQL | Pending |
| --- | --- | --- |
| PodNotReady | `max by (namespace, pod) (kube_pod_status_ready{condition="true",namespace=~"uat|prod|monitoring"}) == 0` | 5m |
| PodCrashLoop | `max by (namespace, pod, container) (kube_pod_container_status_waiting_reason{reason="CrashLoopBackOff",namespace=~"uat|prod|monitoring"}) > 0` | 2m |
| NodeMemoryHigh | `100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) > 85` | 5m |

Set each rule's labels to `severity=warning`, add a useful summary and
description, and route it to the Discord contact point. The node rule uses the
node-exporter metrics retained by the chart configuration.

## Test alerts and troubleshooting

Use the Grafana rule editor's **Preview** action to check each query. To test
delivery without changing a workload, temporarily create a Grafana-managed
test rule with query `vector(1)`, set its condition to `IS ABOVE 0`, and set the
pending period to `0s`. Confirm that Discord receives it, then delete the test
rule.

If metrics or logs are missing, check:

```bash
kubectl -n monitoring get pods
kubectl -n monitoring get svc
kubectl -n uat get networkpolicy
kubectl -n prod get networkpolicy
```

The namespace policies allow ingress-nginx and monitoring namespace traffic.
Do not open Grafana's port in the EC2 security group; use the SSH tunnel or
`kubectl port-forward`.
