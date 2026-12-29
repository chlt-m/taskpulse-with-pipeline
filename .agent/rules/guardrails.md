---
name: project-verification-and-guardrails
version: 1.0
trigger: always_on
description: Mandatory file access restrictions, command execution guardrails, and verification rules for TaskPulse Mini.
---

# Verification & Guardrails Rules

These rules apply unconditionally across the entire `taskpulse_with_pipeline` workspace. They protect secrets, repository integrity, infrastructure state, and production stability.

---

## 1. File & Path Access Guardrails

### 1.1 Never Read, Print, or Write (Secrets & Sensitive State)
Agents **MUST NOT** read, inspect, echo, or modify the following files/patterns (even for debugging):
- **Environment & Credentials:** `.env`, `.env.*` *(Exception: `.env.example` is allowed)*
- **Keys & Certificates:** `*.pem`, `*.key`, `*.crt`, `*.p12`, `*.pfx`, `id_rsa*`, `id_ed25519*`
- **Cluster & Secret Manifests:** `kubeconfig*`, `*secret*.yaml`, `*secret*.yml` *(Exception: `*.secret.yaml.example`, `secret.yaml.example`)*
- **Terraform Sensitive Files:** `infra/terraform/*.tfvars`, `*.tfstate`, `*.tfstate.*` *(Exception: `terraform.tfvars.example`)*
- **Host / User Credential Stores:** `~/.aws/`, `~/.ssh/`, `~/.kube/`, `~/.docker/config.json`

> If real configuration values are needed, ask the user to verify or provide non-secret details, or work exclusively with `*.example` templates.

### 1.2 Never Read or Edit Directly (VCS & Generated Internals)
- **`.git/`** — Never read, edit, or delete files inside `.git/`. Interact with Git only via CLI commands permitted in Section 2.
- **`.terraform/` & `.terraform.lock.hcl`** — Never hand-edit; managed exclusively by Terraform CLI after explicit user approval.
- **Build / Cache / Dependency Folders:** `node_modules/`, `dist/`, `build/`, `.vite/`, `__pycache__/`, `.venv/`, `venv/`, `.pytest_cache/`, `.coverage`, `*.log`, `crash.log`.

### 1.3 Ask Before Modifying (Protected / High-Impact Files)
Stop and request explicit user confirmation before editing:
- **Production GitOps & ArgoCD:** `infra/gitops/overlays/prod/**`, `infra/gitops/argocd/app-prod.yaml`
- **Infrastructure & Ops Scripts:** `infra/terraform/**`, `infra/scripts/**` (`backup.sh`, `restore.sh`, `setup-ec2-k3s.sh`)
- **Ansible Bootstrap:** `infra/ansible/**` (especially local `inventory.ini` and `group_vars/all.yml`)
- **Pipeline & Core Configs:** `Jenkinsfile`, `docker-compose.yml`, `.gitleaks.toml`, `.gitignore`
- **Agent Rules:** `.agent/rules/**` (do not self-modify unless explicitly asked)
- **Shared App Contracts:** DB models/schemas, `services/*/requirements.txt`, `services/task-ui/package.json`, `services/*/app/shared/**`, and `services/task-ui/src/components/**`

---

## 2. Command Execution Guardrails

### 2.1 Strictly Forbidden Commands (Never Run)
- **Unscoped / Recursive Deletion:** `rm -rf /`, `rm -rf .`, `rm -rf .git`, `Remove-Item -Recurse -Force` on workspace root or parent folders, `del /s /q` across project directories.
- **Secret Dumping or Exfiltration:** `cat .env`, `Get-Content .env`, dumping full `env` / `printenv` / `Get-ChildItem Env:` into output, or sending local files/environment variables to external endpoints.
- **Security & Policy Bypass:** `--no-verify` on Git commits, disabling Gitleaks/Trivy checks, `git push --force` to `main` or `uat`.

### 2.2 Ask First Before Running (Requires Explicit User Approval)
Always explain **what** the command does, **which** files/resources are affected, and wait for confirmation before running:
- **File/Folder Deletion or Destructive Moves:** Any `rm`, `rm -rf`, `rmdir`, `del`, `Remove-Item`, `mv` / `Move-Item` that overwrites or removes tracked/untracked files.
- **Git History & Remote Mutations:** `git push`, `git reset --hard`, `git clean -fd` / `-fdx`, `git rebase`, `git checkout -- <file>`, `git restore`, `git branch -D`, `git merge` (especially targeting `uat` or `main`).
- **Docker & Database State Destruction:** `docker compose down -v` (wipes `pgdata` volume), `docker volume rm`, `docker system prune -a`, `DROP TABLE`, `TRUNCATE`, `DELETE` without `WHERE`, or executing `infra/scripts/restore.sh`.
- **Cloud / Kubernetes / IaC Mutations:** `terraform apply`, `terraform destroy`, `terraform import`, `terraform state ...`, `kubectl apply`, `kubectl delete`, `helm install` / `upgrade` / `uninstall`, `argocd app sync` / `delete`.
- **Dependency Installation:** `pip install`, `npm install`, `npm update` when altering environment/lockfiles.

### 2.3 Safe Commands (Allowed Without Asking)
- **Read-Only Inspection:** `git status`, `git diff`, `git log -n ...`, directory listings, and code search (`rg`, `grep`, `Select-String`) excluding paths in Section 1.1–1.2.
- **Local Verification:** Targeted `pytest`, `npm run build` / `npx tsc --noEmit`, `docker compose config`, `docker compose ps`, `docker compose logs`, `curl` checks against local ports (`localhost:8000`, `localhost:8001`, `localhost:3000`).
- **Offline Static Validation:** `terraform fmt -check`, `terraform validate`, `kubectl kustomize` (read-only rendering without cluster apply).

---

## 3. Mandatory Verification Protocol

Before reporting any task as complete, verify every applicable layer **after your final edit**:

1. **Secret & Hygiene Check:**
   - Run `git status` and `git diff` to verify only intended files changed and no secrets, credentials, `.env`, `*.tfvars`, `*.tfstate`, or `*.pem` files were introduced or staged.
2. **Backend (`services/task-service`, `services/status-service`):**
   - Confirm `router` -> `service` -> `repository` separation and `GET /health` (`200 {"status": "ok"}`) are preserved.
   - Run targeted `pytest` tests and/or `curl` checks covering happy path and error cases (`404`, `422`, invalid state transitions).
3. **Frontend (`services/task-ui`):**
   - Run TypeScript / build verification (`npm run build` or `npx tsc --noEmit`) when modifying UI or API wiring.
4. **Docker / Infra (`docker-compose.yml`, `infra/`):**
   - Validate syntax (`docker compose config`, `terraform validate`, `kubectl kustomize`) without mutating live cloud/cluster state.
5. **Truthful Reporting:**
   - Only report checks as passing if you ran them **after the last edit** and directly observed their output.
   - If a check could not run (e.g., Docker daemon stopped, missing local runtime, or blocked by a guardrail), explicitly state what was **not** verified and why.
