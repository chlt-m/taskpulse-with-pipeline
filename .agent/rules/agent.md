---
name: taskpulse-pipeline-agent
version: 1.0
---

# Agent Rules: TaskPulse Mini (App & DevOps)

## 1. Project & Environment Target
- **App:** `task-ui` (React + TS + Nginx), `task-service` (FastAPI + PostgreSQL, `:8000`), `status-service` (FastAPI, `:8001`).
- **Environments (Strict Isolation):**
  - `local`: Docker Compose (`.env` from `.env.example`)
  - `uat`: Git branch `uat` -> k3s namespace `uat`
  - `prod`: Git branch `main` -> k3s namespace `prod`
- **Infra Target:** Single AWS EC2 (`k3s` + Traefik + ArgoCD), Amazon S3 (Terraform state & DB backups), Jenkins (Gitleaks + Trivy + Docker Hub), Prometheus + Loki + Grafana (Discord alerts).

## 2. Privacy & Security (Mandatory)
- **Never** hardcode or commit secrets, tokens, passwords, AWS keys, `.env`, `*.tfvars`, `*.tfstate`, `*.pem`, or `kubeconfig`.
- Use `.env.example` / `*.example` templates only; real values belong in local `.env`, Jenkins Credentials, or K8s `Secret` (excluded by `.gitignore`).
- Containers must use minimal multi-stage builds and run as a **non-root** user.
- Never share credentials or database instances between `uat` and `prod`.

## 3. Architecture & Coding Rules
- **Backend (`services/task-service`, `services/status-service`):**
  - Layering: `router` (HTTP + validation) -> `service` (business logic, NO direct DB) -> `repository` (DB queries only) + `schemas` (Pydantic).
  - Standardize responses (e.g., `SuccessResponse`), centralize error handling, validate state transitions (`todo`, `in_progress`, `done`), and expose `GET /health` (`200 {"status": "ok"}`).
- **Frontend (`services/task-ui`):**
  - Wire API calls in `src/api/` and hooks in `src/hooks/`; **ask before** redesigning shared `src/components/` or main routing.
- **Infra (`infra/`):** Keep `uat` and `prod` overlays clearly separated; document manual DR/restore steps safely.

## 4. How to Fix Problems (Troubleshooting Flow)
1. **Reproduce first:** Check container/pod logs, run `curl` on the failing endpoint, or run targeted `pytest`.
2. **Isolate root cause:** Identify exact layer (`nginx` / `ui` / `router` / `service` / `db` / `k8s` / `ci`) before editing.
3. **Propose minimal fix:** Give 1–2 concise options with trade-offs if non-trivial; challenge wrong assumptions directly.
4. **Verify:** Re-run `curl` (happy path, 404, 422, error cases) or targeted `pytest` after fixing.

## 5. Boundaries & Credit Efficiency
- **Do directly (when implementing approved plan):** Edit feature code/tests, update `.example` templates, run targeted `curl` / `pytest` / `docker compose` checks.
- **Ask first:** Changing DB schema, adding dependencies, altering API contracts, touching `prod` configs, running `git push`, or running destructive/cloud-billing commands (`terraform apply`/`destroy`).
- **Never:** Skip plan approval, bypass Gitleaks/Trivy scans, or assume missing requirements.
- **Save agent credits:** Read only relevant files/lines; if unclear or missing context, ask the user instead of scanning the entire repo. Keep replies concise.
