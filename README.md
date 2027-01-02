# TaskPulse Mini — DevOps & GitOps Portfolio

**English** | [ภาษาไทย](README.th.md)

TaskPulse Mini is a sample task-tracking application used to demonstrate software delivery and operations with Terraform, Ansible, Jenkins, k3s, and Argo CD, from testing and image builds to GitOps deployment and monitoring.

> **Status:** The original infrastructure and servers have been removed. This repository is a portfolio, not a running service. Recreating it requires reviewing and configuring the resources again.
>
> **Warning:** The current login is test-only Basic Auth in Nginx; the backends do not enforce authentication. Do not expose this system publicly or use it for real data. Cloud resources can incur charges, and apply, destroy, sync, or restore operations may change or delete data.

## Documentation

- [Local getting-started guide](docs/getting-started.md) (Thai)
- [Architecture and delivery](docs/architecture.md) (Thai)
- [Jenkins pipeline](Jenkinsfile) and [Terraform workflow](.github/workflows/terraform.yml)
- [Pipeline and workflow diagrams (PDF)](PIPELINE%20DEVOPS.pdf)

Domain names, images, and resources may refer to the former environment. Review the source and replace environment-specific values before reuse.

## Application

| Component | Responsibility |
| --- | --- |
| `task-ui` | React and TypeScript frontend served by Nginx on container port 8080. |
| `task-service` | FastAPI service on port 8000 for task CRUD and PostgreSQL access. |
| `status-service` | FastAPI service on port 8001 that queries `task-service` and summarizes tasks by status. |
| PostgreSQL | Persistent task storage, separated between UAT and production workloads. |

Task endpoints are `GET` and `POST /api/v1/tasks`, `PATCH` and `DELETE /api/v1/tasks/{id}`. The summary endpoint is `GET /api/v1/summary`. Both backends expose `GET /health` for Kubernetes liveness and readiness probes.

Non-sensitive settings such as `APP_ENV`, `LOG_LEVEL`, database connection details, and `TASK_SERVICE_URL` are configured per environment. Sensitive values such as database credentials belong in Secrets, not plaintext Git files.

## Project overview

The original design uses a single AWS EC2 instance with Amazon S3 and Docker Hub. UAT and production use separate Git branches, Kubernetes namespaces, and ingress rules; Argo CD reconciles the desired state from Git. A single shared host is a trade-off in cost and simplicity, not a highly available production design.

---

## CI / DevSecOps / GitOps flow

1. **Source:** Pull requests to `dev` or `main` run checks without publishing. A push to `dev` can publish to UAT; publishing from `main` requires an associated merged PR.
2. **Jenkins CI:** Syntax checks, Gitleaks, dependency audits, and unit and integration tests run first. Eligible builds produce Docker images, scan them with Trivy, and push environment- and commit-tagged images to Docker Hub.
3. **GitOps:** Jenkins updates the image tags in the UAT or production overlay. Its commit includes `[skip jenkins]` to prevent a Jenkins loop without skipping GitHub Actions. Argo CD syncs the manifests to k3s; a Git revert can roll back a deployment.
4. **Traffic and observability:** ingress-nginx and cert-manager manage routing and TLS. Prometheus, Grafana, Loki, and Alloy collect and display metrics and logs; Grafana can send alerts to Discord.

---

## Tools and responsibilities

| Tool / service | Role |
| --- | --- |
| Terraform, EC2, IAM, S3 | AWS infrastructure, remote state, and PostgreSQL backups. |
| Ansible | Repeatable host bootstrap and platform installation. |
| Cloudflare DNS | DNS and optional proxy in front of ingress. |
| Docker and Docker Hub | Build, distribute, and run application images. |
| Jenkins, Gitleaks, Trivy | CI, secret scanning, dependency checks, and image scanning. |
| k3s, Helm, Argo CD | Lightweight Kubernetes, platform charts, and GitOps deployment. |
| ingress-nginx and cert-manager | HTTP routing and Let's Encrypt certificates. |
| PostgreSQL | Persistent application data and backups. |
| Prometheus, Loki, Alloy, Grafana | Metrics, logs, dashboards, and alerting. |

---

## Configuration, secrets, and backups

Keep non-sensitive configuration separate from secrets and do not commit plaintext credentials. Jenkins uses a Docker Hub push token; Kubernetes uses a read-only pull token supplied by External Secrets Operator from AWS SSM. PostgreSQL backups are sent to S3; restores are manual and should be tested carefully.

### Terraform workflow

For matching paths, PRs check formatting and validate without AWS credentials; a manual plan does not apply changes. A push to `main` and manual apply/destroy runs use the `infra-prod` environment. Configure required reviewers to approve the job **before** it creates its plan and applies it; that approval cannot review the same run's plan. Review a plan separately in a secure environment first. Plans are not uploaded as artifacts, and logs do not display plan details or outputs. A failed apply may have partially changed resources; inspect diagnostics and state securely. After apply, `terraform output -raw ec2_public_ip` can be run from a machine configured for the remote backend with state access.

### Docker Hub retention

Jenkins checks Git tags and live UAT/production workloads, keeps the 10 most recent releases per environment, and rechecks before each deletion. It stops before deleting if the cluster cannot be read or required deployments are missing.

After syncing the cluster manifests, an administrator must configure a Jenkins Secret file credential named `dockerhub-cleanup-kubeconfig` for the `cicd/dockerhub-cleanup` ServiceAccount, using an accessible API server and the correct CA. The supplied RBAC permits workload reads only in `uat` and `prod`. Do not use a cluster-admin kubeconfig or place tokens in Git or logs. Maintain the credential's validity; cleanup fails without deleting if it is missing or expired, without undoing an already published release. Actual deletion also requires Delete permission on the `dockerhub` credential.

`DOCKERHUB_CLEANUP_APPLY` defaults to `false` (dry run). Reading state and deleting are not atomic: before enabling deletion, stop deployments and rollbacks in both environments throughout cleanup, review the dry run, enable it only for that window, and return it to `false` afterward.

---

## Project structure

```text
taskpulse_with_pipeline/
├── .agent/rules/                # AI agent context and rules
├── .env.example                 # Example environment; never commit the real .env
├── .gitleaks.toml               # Secret scanner configuration
├── .gitignore                   # Excludes local secrets, state, and build artifacts
├── docker-compose.yml           # Local application and PostgreSQL
├── Jenkinsfile                  # CI / DevSecOps pipeline
├── PLAN.md                      # Original project plan
├── plan_application.md          # Original application plan
├── README.md / README.th.md     # English and Thai overviews
├── services/
│   ├── task-ui/                 # React, TypeScript, Nginx
│   ├── task-service/            # FastAPI CRUD, PostgreSQL, tests
│   └── status-service/          # FastAPI summary service and tests
├── infra/
│   ├── ansible/                 # EC2 and k3s bootstrap
│   ├── terraform/               # AWS infrastructure and bootstrap
│   ├── gitops/                  # Argo CD applications, base, cluster, overlays
│   ├── monitoring/              # Monitoring values and alert guide
│   └── scripts/                 # Backup and restore scripts
└── docs/                        # Architecture and troubleshooting notes
```

---

## Tools and prerequisites

- **Local application:** Git and Docker Compose; Python 3.11+ and Node.js 20+ for local development and tests. curl or Postman can be used to explore the APIs.
- **Cloud and Kubernetes:** AWS account and CLI, Terraform, Ansible, k3s, kubectl, Helm, ingress-nginx, cert-manager, Argo CD, and DNS configuration.
- **CI/CD and observability:** Docker Hub, Jenkins, Gitleaks, Trivy, Prometheus, Loki, Alloy, and Grafana.

See the [local guide](docs/getting-started.md) for running the application. Cloud tools and credentials are not required for local Compose usage.

