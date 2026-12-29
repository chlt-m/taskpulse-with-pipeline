# Application Implementation Plan — TaskPulse Mini

> **Status:** Completed & Verified Locally (พร้อมสำหรับเริ่มทำ Milestone 2 ด้าน DevOps ต่อ)
> **Scope:** Application & Local Containerization Only (แยกออกมาจาก `PLAN.md` Milestone 1)
> **Note:** ยังไม่สร้าง Git repo, Terraform, Jenkins, k3s หรือติดตั้งเครื่องมือ DevOps ใดๆ ในเฟสนี้

---

## Target Architecture (Local Phase)

1. **`task-service`** (`services/task-service/`, Python FastAPI, port `8000`)
   - จัดการ CRUD รายการงาน (`todo`, `in_progress`, `done`) เชื่อมต่อกับ PostgreSQL (SQLAlchemy)
   - แยกโครงสร้างภายใน: `router.py` -> `service.py` -> `repository.py` + `schemas.py` + `models/` + `shared/`
   - Endpoints:
     - `GET /health` -> `200 {"status": "ok"}` (เช็ก DB connectivity ด้วยใน readiness หรือแยกชัดเจน)
     - `GET /api/v1/tasks` (รองรับ filter `status` / pagination)
     - `POST /api/v1/tasks`
     - `PATCH /api/v1/tasks/{id}` (อัปเดต title / description / status พร้อม validate state)
     - `DELETE /api/v1/tasks/{id}`
2. **`status-service`** (`services/status-service/`, Python FastAPI, port `8001`)
   - สรุปจำนวนงานแยกตามสถานะ (`todo`, `in_progress`, `done`, `total`)
   - อ่านข้อมูลผ่าน API ของ `task-service` (หรือ query DB ตามขอบเขตที่ตกลง — แนะนำเรียก `task-service` ผ่าน HTTP เพื่อจำลอง service-to-service communication จริงตาม `Readme.md`)
   - Endpoints:
     - `GET /health` -> `200 {"status": "ok"}`
     - `GET /api/v1/summary`
3. **`task-ui`** (`services/task-ui/`, React + TypeScript + Vite -> serve ผ่าน Nginx port `80`)
   - แสดง Dashboard สรุปจำนวนงาน (ดึงจาก `status-service`), รายการงาน, ฟอร์มเพิ่มงาน, เปลี่ยนสถานะ, ลบงาน
   - Nginx reverse-proxy `/api/tasks` -> `task-service:8000` และ `/api/summary` -> `status-service:8001` (เพื่อไม่ต้อง hardcode CORS/host ซับซ้อนใน local & k8s)
4. **PostgreSQL** (รันผ่าน Docker Compose ใน local, เตรียมพร้อมสำหรับแยก `uat` / `prod` ในเฟสถัดไป)

---

## Step-by-Step Implementation Checklist

### Step 1: Shared Contract & Env Config
- [x] ยืนยัน API contract (Request/Response wrapper เช่น `SuccessResponse` และ Error format) ระหว่าง `task-service`, `status-service`, และ `task-ui`
- [x] เติมค่าตัวอย่างใน `.env.example` ให้ครบทั้ง 3 services (ไม่มี secret จริง)

### Step 2: Implement `task-service`
- [x] สร้างโครงสร้าง `app/` (`main.py`, `core/config.py`, `core/database.py`, `models/`, `schemas/`, `repositories/`, `services/`, `routers/`, `shared/`)
- [x] สร้าง SQLAlchemy model `Task` (`id`, `title`, `description`, `status`, `created_at`, `updated_at`)
- [x] Implement CRUD + state validation (`todo`, `in_progress`, `done`) + `GET /health`
- [x] เขียน `tests/` ด้วย `pytest` สำหรับ business logic & API endpoints สำคัญ

### Step 3: Implement `status-service`
- [x] สร้างโครงสร้าง `app/` (`main.py`, `core/config.py`, `services/`, `routers/`)
- [x] Implement `GET /api/v1/summary` เรียกข้อมูลจาก `TASK_SERVICE_URL` (พร้อม timeout & error handling กรณี `task-service` ไม่ตอบ) + `GET /health`
- [x] เขียน `tests/` ด้วย `pytest` (mock HTTP call ของ `task-service`)

### Step 4: Implement `task-ui`
- [x] สร้างโปรเจกต์ React + TypeScript + Vite (`src/api/`, `src/hooks/`, `src/types/`, `src/components/`, `App.tsx`)
- [x] เชื่อม API CRUD ของ `task-service` และ summary ของ `status-service`
- [x] ตั้งค่า `nginx.conf` สำหรับ SPA fallback และ proxy API path

### Step 5: Containerization & Local Verification
- [x] เขียน multi-stage `Dockerfile` (base image ขนาดเล็ก + non-root user) ให้ครบทั้ง `task-service`, `status-service`, `task-ui`
- [x] เขียน `docker-compose.yml` (postgres + volume + healthcheck + `task-service` + `status-service` + `task-ui`)
- [x] ทดสอบรัน `docker compose up --build` และทดสอบด้วย `curl` + `pytest` (เหลือเปิดทดสอบหน้า UI ผ่าน browser จริงที่ `http://localhost:3000` หากต้องการเช็ก visual)

---

## Out of Scope (ทำในเฟส DevOps ภายหลังด้วยตนเอง)
- สร้าง GitHub repositories (`app-repo` / `infra-gitops-repo`) และ branch `uat` / `main`
- Terraform (`infra/terraform/`) และ AWS EC2 / S3
- k3s, ArgoCD, ingress-nginx and cert-manager (`infra/gitops/`)
- Jenkins, Gitleaks, Trivy (`Jenkinsfile`)
- Prometheus, Loki, Grafana, Discord Webhook (`infra/monitoring/`)
