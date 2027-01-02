# TaskPulse Mini — DevOps & GitOps Portfolio

**ภาษาไทย** | [English](README.md)

โปรเจกต์ตัวอย่างสำหรับศึกษา software delivery และ operations โดยใช้แอปจัดการงานขนาดเล็กกับ Terraform, Ansible, Jenkins, k3s และ Argo CD ตั้งแต่ทดสอบ สร้าง image ไปจนถึง GitOps และ monitoring

> **สถานะ:** infrastructure และเซิร์ฟเวอร์เดิมถูกลบแล้ว repository นี้เป็น portfolio ไม่ใช่บริการออนไลน์ที่พร้อมใช้งาน การสร้างระบบขึ้นใหม่ต้องตรวจสอบและกำหนดค่าทรัพยากรด้วยตนเอง
>
> **คำเตือน:** login ปัจจุบันเป็น Basic Auth สำหรับทดสอบใน Nginx เท่านั้น backend ไม่มี authentication ในตัว ไม่เหมาะกับข้อมูลจริงหรือการเปิดสู่สาธารณะ การใช้ cloud อาจมีค่าใช้จ่าย และคำสั่ง apply, destroy, sync หรือ restore อาจเปลี่ยนหรือลบข้อมูล

- [คู่มือทดลองใช้งานบนเครื่อง](docs/getting-started.md)
- [สถาปัตยกรรมและการส่งมอบ](docs/architecture.md)
- [Jenkins pipeline](Jenkinsfile) และ [Terraform workflow](.github/workflows/terraform.yml)
- [แผนภาพ Pipeline และ Workflow (PDF)](PIPELINE%20DEVOPS.pdf)

เนื้อหาด้านล่างเป็นภาพรวมเดิมของโปรเจกต์ ค่า domain, image และ resource อาจอ้างอิงสภาพแวดล้อมเก่า โปรดตรวจสอบ source และตั้งค่าใหม่ก่อนใช้งาน

## Application Specification (Sample Workload)
แอปพลิเคชันตัวอย่างที่ใช้ทดสอบ pipeline และการทำงานของระบบจริงในโปรเจกต์นี้คือ **TaskPulse Mini** ระบบจัดการรายการงานขนาดเล็กที่ออกแบบให้เบา เหมาะกับพอร์ตสาย DevOps และแยกส่วนการทำงานชัดเจน

### 1. โครงสร้าง Services
- **Frontend (`task-ui`):** สร้างด้วย **React + TypeScript** build เป็น static bundle แล้วเสิร์ฟผ่าน **Nginx** (พอร์ต `8080` ภายใน container) แสดงรายการงานและสถานะสรุปผ่าน API
- **Backend Service 1 (`task-service`):** สร้างด้วย **Python (FastAPI)** (พอร์ต `8000`) รับผิดชอบ CRUD รายการงาน (สร้าง/ดู/อัปเดตสถานะ/ลบงาน) และเชื่อมต่อกับ **PostgreSQL**
- **Backend Service 2 (`status-service`):** สร้างด้วย **Python (FastAPI)** (พอร์ต `8001`) รับผิดชอบสรุปจำนวนงานแยกตามสถานะ (`todo`, `in_progress`, `done`) โดยเรียกข้อมูลจาก `task-service` และส่งผลให้ Frontend

### 2. Health Check & Probes
- ทุก backend service มี endpoint `GET /health` ที่คืนค่า HTTP `200` (`{"status": "ok"}`)
- ใช้เป็นเป้าหมายของ Kubernetes **Liveness Probe** และ **Readiness Probe** เพื่อตรวจสอบความพร้อมของ pod ก่อนรับทราฟฟิกและรีสตาร์ทอัตโนมัติหากค้างหรือผิดปกติ

### 3. Environment Variables & Secrets
แยกค่าคอนฟิกตาม environment (`uat` และ `prod`) เพื่อป้องกันการปะปนของข้อมูลและ credential:

- **Non-sensitive Config (`ConfigMap`):**
  - `APP_ENV`: `uat` หรือ `prod`
  - `LOG_LEVEL`: `info` หรือ `debug`
  - `DB_HOST`, `DB_PORT`, `DB_NAME`: ข้อมูลการเชื่อมต่อฐานข้อมูล PostgreSQL ของแต่ละฝั่ง
  - `TASK_SERVICE_URL`: URL ภายใน cluster ของ `task-service` ที่ status service ใช้เรียกข้อมูล (เช่น `http://task-service:8000`)
- **Sensitive Data (`Secret` — ไม่เก็บ plain text ใน Git):**
  - `DB_USER`, `DB_PASSWORD`: ชื่อผู้ใช้และรหัสผ่านของฐานข้อมูล PostgreSQL

  ## อธิบายเพิ่มเติม
  องค์ประกอบของระบบ (Components)
  task-ui (Frontend — React + TypeScript):

  หน้าที่: แสดงรายการงาน ฟอร์มเพิ่ม/อัปเดตสถานะงาน และแดชบอร์ดตัวเลขสรุปสถานะงาน

  การรัน: Build เป็น static files และเสิร์ฟผ่าน Nginx container

  task-service (Backend Service 1 — Python FastAPI, พอร์ต 8000):

  หน้าที่: จัดการข้อมูลหลัก (CRUD) ของรายการงาน (todo, in_progress, done) เชื่อมต่อกับฐานข้อมูล PostgreSQL และให้ status-service เรียกข้อมูล

  Endpoint หลัก: GET /api/v1/tasks, POST /api/v1/tasks, PATCH /api/v1/tasks/{id}, DELETE /api/v1/tasks/{id}, GET /health

  status-service (Backend Service 2 — Python FastAPI, พอร์ต 8001):

  หน้าที่: เรียก task-service เพื่อคำนวณและสรุปจำนวนงานแยกตามสถานะ แล้วส่งให้หน้าบ้านแสดงผลผ่าน Nginx

  Endpoint หลัก: GET /api/v1/summary, GET /health

  postgres (Database — PostgreSQL):

  หน้าที่: เก็บข้อมูลรายการงานแบบถาวร (Persistent) แยกฐานข้อมูล/สิทธิ์ระหว่าง UAT และ Production
  ##

### tool overview and target
# Cloud-Native & GitOps Microservices Portfolio Project

## ภาพรวมโปรเจกต์ (Project Overview)
โปรเจกต์นี้จำลองระบบปฏิบัติการและส่งมอบซอฟต์แวร์ (Software Delivery & Operations) แบบครบวงจรสำหรับแอปพลิเคชัน Microservices ขนาดเล็กที่ประกอบด้วย **React + TypeScript** และ **Python (FastAPI)** โดยออกแบบสถาปัตยกรรมให้สอดคล้องกับข้อจำกัดด้านงบประมาณและทรัพยากร (รันบน **AWS EC2 เพียง 1 เครื่อง** ร่วมกับ **Amazon S3** และ **Docker Hub**)

ระบบแยกสภาพแวดล้อม **UAT** และ **Production** ออกจากกันผ่านการแยก Branch ของโค้ด, การแยก Namespace และ Ingress บน Kubernetes (`k3s`) รวมถึงใช้แนวทาง **GitOps** ผ่าน **ArgoCD** เพื่อให้สถานะของระบบบน cluster สอดคล้องกับ Git repository อย่างตรวจสอบย้อนกลับได้

---

## Pipeline Flow (CI / DevSecOps / GitOps CD)

1. **Source & Branching:**
   - PR เข้า `dev` หรือ `main` ผ่านการตรวจโดยไม่ publish; push เข้า `dev` สามารถ publish ไป UAT ได้ ส่วน `main` ต้องสัมพันธ์กับ PR ที่ merge แล้วก่อน publish ไป Production
2. **Continuous Integration & DevSecOps (Jenkins):**
   - **Secret Scan (`Gitleaks`):** ตรวจสอบหา credential หรือ secret ที่อาจหลุดปะปนใน repository
   - **Build & Vulnerability Scan (`Docker` + `Trivy`):** สร้าง container image พร้อมสแกนหาช่องโหว่ (CVE) ก่อนนำไปใช้งาน
   - **Push Image:** ส่ง image ที่ผ่านเกณฑ์ขึ้น **Docker Hub** โดยติด tag ตาม environment และ commit SHA
   - **Manifest Update:** อัปเดต image tag ใน GitOps overlay ของฝั่ง `uat` หรือ `prod`; commit ที่ Jenkins สร้างติด `[skip jenkins]` เพื่อไม่ให้ Jenkins pipeline วนซ้ำ โดยไม่ข้าม GitHub Actions
3. **Continuous Deployment — GitOps (ArgoCD):**
   - **ArgoCD** ตรวจจับการเปลี่ยนแปลงของ manifest ใน Git และทำการ sync สถานะลงสู่ `k3s` cluster ใน namespace ที่สอดคล้องกัน (`uat` หรือ `prod`)
   - หากเกิดปัญหาหลัง deploy สามารถทำ **Rollback** ได้โดยการ revert commit ใน Git เพื่อให้ ArgoCD คืนค่ากลับไปยังเวอร์ชันก่อนหน้า
4. **Traffic Routing & Observability:**
   - **ingress-nginx + cert-manager** แยก hostname UAT/Prod และออก HTTPS ผ่าน Let's Encrypt
   - **Prometheus + Loki + Grafana Alloy + Grafana** เก็บ metrics และ logs ของระบบ พร้อมส่ง alert ไปยัง **Discord** เมื่อเกิดความผิดปกติ โดย ArgoCD จัดการ chart และ config

---

## บทบาทของแต่ละ Tool และเหตุผลที่เลือกใช้

| Tool / Service | บทบาทในโปรเจกต์ | เหตุผลที่เลือกใช้ / Trade-off |
| :--- | :--- | :--- |
| **Terraform** | สร้างและจัดการ AWS infrastructure (EC2, Security Group, IAM Role, S3) | จัดการโครงสร้างพื้นฐานเป็นโค้ด (IaC) ทำซ้ำได้ และเก็บ `terraform.tfstate` บน S3 เพื่อความปลอดภัยและแชร์สถานะได้ |
| **Cloudflare DNS** | ชี้ hostname จาก Cloudflare ไปยัง EC2 และ proxy HTTP/HTTPS ไปยัง ingress-nginx | แยก DNS ออกจาก AWS; ตั้ง DNS records ใน Cloudflare |
| **Amazon EC2** | โฮสต์หลักสำหรับรัน `k3s` cluster และ workload ของโปรเจกต์ | เลือกใช้เครื่องเดียวขนาดเหมาะสมกับงบและเปิด/ปิดตามรอบการใช้งานเพื่อคุมเครดิตฟรี |
| **Amazon S3** | เก็บ Terraform state และไฟล์สำรองฐานข้อมูล (PostgreSQL backup) | ต้นทุนต่ำ รองรับ versioning และ lifecycle policy สำหรับจัดการไฟล์ย้อนหลังอัตโนมัติ |
| **Docker & Docker Hub** | แพ็กแอปพลิเคชันเป็น container และเก็บ image | มาตรฐานการแพ็กแอปให้รันเหมือนกันทุก environment และใช้พื้นที่ฟรีของ Docker Hub สำหรับโปรเจกต์ทดลอง |
| **Jenkins** | รัน CI pipeline, สแกนความปลอดภัย และอัปเดต manifest | ยืดหยุ่นสูง ปรับแต่ง step pipeline ได้ละเอียด และเป็นที่นิยมในองค์กร |
| **Gitleaks & Trivy** | สแกน secret ในโค้ด และสแกนช่องโหว่ของ dependency / container image | ทำงานไว ติดตั้งง่าย ไม่กินทรัพยากรหนักเท่าเครื่องมือสแกนขนาดใหญ่ เหมาะกับเครื่องเดียว |
| **k3s** | Kubernetes distribution ขนาดกะทัดรัด | ใช้ทรัพยากร (CPU/RAM) น้อยกว่า Kubernetes มาตรฐาน เหมาะสำหรับรันบน EC2 เครื่องเดียว |
| **ArgoCD** | ทำ GitOps CD ดึง state จาก Git ไป apply บน cluster | ทำให้ Git เป็น Single Source of Truth ตรวจสอบประวัติการเปลี่ยนแปลงและทำ rollback ได้ชัดเจน |
| **ingress-nginx + cert-manager** | จัดการ HTTP/HTTPS ingress และออก TLS certificate ผ่าน Let's Encrypt | ใช้ staging ทดสอบ HTTP-01 ก่อนเปลี่ยนไป production issuer |
| **PostgreSQL** | ฐานข้อมูลหลักของระบบ | รองรับ transactional workload ได้ดี ใช้งานคู่กับ PVC และสคริปต์ `pg_dump` ส่งขึ้น S3 |
| **Prometheus + Loki + Alloy + Grafana** | เก็บ metrics (Prometheus), เก็บ logs (Loki ผ่าน Alloy) และแสดงผล/แจ้งเตือน (Grafana) | ครอบคลุมทั้ง metrics และ logs ในชุดเดียว และรองรับ webhook ไปยัง Discord ได้ง่าย |

---

## การจัดการ Configuration, Secrets และ Database Backup/Restore
- **Config vs. Secret:** แยกค่า config ทั่วไปออกจากข้อมูลลับ โดยไม่เก็บ plain-text secret ลงใน Git และแยกค่าตาม environment (`uat` / `prod`)
- **Docker Hub:** Jenkins ใช้ token สำหรับ push images ส่วน Kubernetes ใช้ read-only pull token ที่ External Secrets Operator ดึงจาก AWS SSM; ไม่ใช้ push token ใน cluster
- **Backup & Restore:** สำรองข้อมูล PostgreSQL เป็นไฟล์บีบอัดส่งขึ้น S3 ตามรอบเวลา ส่วนการ restore ทำแบบ manual พร้อมซ้อมกู้คืนเพื่อป้องกันการเขียนทับข้อมูลสำคัญโดยไม่ตั้งใจ

### Terraform workflow

PR ตรวจ format และ validate โดยไม่ใช้ AWS credentials; การสั่ง `plan` เองจะไม่ apply
ส่วน push ไป `main` และการสั่ง `apply`/`destroy` จะใช้ environment `infra-prod`:
ตั้ง Required reviewers เพื่ออนุมัติ **ก่อน** สร้าง plan และ apply ใน job เดียวกัน
จึงไม่สามารถตรวจ plan ของ run นั้นก่อนอนุมัติได้ หากต้องการตรวจรายละเอียดให้รัน
plan ในเครื่องที่ปลอดภัยก่อน ไฟล์ plan จะไม่ถูกอัปโหลดเป็น artifact และ logs
จะไม่แสดง plan หรือ outputs เมื่อ plan/apply ล้มเหลวให้ตรวจ diagnostics และ state
ในเครื่องที่ปลอดภัย เพราะ apply อาจเปลี่ยนทรัพยากรไปแล้วบางส่วน
หลัง apply ดู IP ด้วย `terraform output -raw ec2_public_ip` จากเครื่องที่ตั้งค่า
remote backend และมีสิทธิ์เข้าถึง state

### Docker Hub retention

Jenkins ตรวจ tag ใน Git และ workload จริงใน `uat`/`prod` ก่อนเสนอรายการลบ
โดยเก็บ 10 release ล่าสุดต่อ environment และตรวจซ้ำก่อนลบแต่ละ tag หากอ่าน
cluster ไม่ได้หรือไม่พบ Deployment ของแอปครบ จะหยุดโดยไม่เริ่มลบ

หลัง sync cluster manifests ให้ผู้ดูแลสร้าง kubeconfig สำหรับ ServiceAccount
`cicd/dockerhub-cleanup` และเพิ่มเป็น Jenkins **Secret file** credential ชื่อ
`dockerhub-cleanup-kubeconfig` โดยใช้ API server ที่ Jenkins เข้าถึงได้และ CA ที่ถูกต้อง
RBAC ที่จัดเตรียมไว้ให้อ่านรายการ workload ได้เฉพาะ `uat` และ `prod`;
อย่าใช้ kubeconfig ของ cluster admin หรือเก็บ token ลง Git/log ตรวจอายุและต่ออายุ
credential ตามวิธีที่ผู้ดูแล cluster เลือก หาก credential ขาดหรือหมดอายุ cleanup
จะล้มเหลวโดยไม่เริ่มลบ แต่ release ที่ publish แล้วจะไม่ถูกยกเลิก Credential
`dockerhub` ต้องมีสิทธิ์ Delete ด้วยเมื่อเปิดการลบจริง

ค่า `DOCKERHUB_CLEANUP_APPLY` ใน Jenkinsfile เริ่มต้นเป็น `false` (dry-run)
เพราะการอ่านสถานะกับการลบไม่ใช่ transaction เดียวกัน หากต้องการลบจริง ต้องหยุด
deploy/rollback ทั้ง UAT และ Prod ตลอดช่วง cleanup ตรวจรายการ dry-run แล้วจึงเปิด
ค่าเป็น `true` สำหรับช่วงนั้น และเปลี่ยนกลับเป็น `false` หลังเสร็จ

---

## Project Structure (โครงสร้างไฟล์และโฟลเดอร์)

```text
taskpulse_with_pipeline/
├── .agent/rules/                # กฎและบริบทการทำงานของ AI Agent (agent.md)
├── .env.example                 # ตัวอย่าง Environment variables (ห้าม commit .env จริง)
├── .gitleaks.toml               # กฎสำหรับสแกน secret ในโค้ด (Milestone 5)
├── .gitignore                   # ป้องกันไฟล์ลับ (.env, *.tfstate, *.tfvars, node_modules, .venv)
├── docker-compose.yml           # รันแอปพลิเคชัน + PostgreSQL บนเครื่อง local (Phase 1)
├── Jenkinsfile                  # CI/DevSecOps pipeline (Milestone 5)
├── PLAN.md                      # แผน DevOps ภาพรวมทั้งโปรเจกต์ (Milestone 1-6)
├── plan_application.md          # แผนเฉพาะการพัฒนา Application & Local Docker (Phase 1)
├── README.md / README.th.md     # เอกสารภาพรวมภาษาอังกฤษและภาษาไทย
├── services/                    # Source code ของแอปพลิเคชัน (แยกไป app-repo ได้ในภายหลัง)
│   ├── task-ui/                 # Frontend (React + TS + Nginx Dockerfile)
│   ├── task-service/            # Backend CRUD + PostgreSQL (FastAPI + Dockerfile + tests)
│   └── status-service/          # Backend Summary (FastAPI + Dockerfile + tests)
├── infra/                       # โครงสร้างพื้นฐานและ GitOps (แยกไป infra-gitops-repo ได้ในภายหลัง)
│   ├── ansible/                 # Idempotent EC2/k3s bootstrap playbook and roles (Milestone 3)
│   ├── terraform/               # IaC สำหรับ AWS: EC2, SG, IAM และ S3 (Milestone 2-3)
│   ├── gitops/                  # Kubernetes manifests, ArgoCD, ESO, ingress and TLS (Milestone 3-4)
│   │   ├── argocd/              # ArgoCD Application specs (cluster, dev/UAT, prod, monitoring)
│   │   ├── cluster/             # ClusterSecretStore, namespace policies and cert-manager templates
│   │   ├── base/                # Base manifests ของแต่ละ service และ PostgreSQL
│   │   └── overlays/            # Config/Ingress/Secret แยกตาม environment (uat / prod)
│   ├── monitoring/              # Prometheus, Loki, Alloy values and Grafana alert guide (Milestone 6)
│   └── scripts/                 # Legacy bootstrap pointer, backup.sh, restore.sh (Milestone 3-4)
└── docs/                        # Architecture diagram และ Troubleshooting Log (Milestone 6)
```

---

## Tools & Prerequisites (รายการเครื่องมือสำหรับติดตั้งและฝึกปฏิบัติเอง)

### Phase 1: Local Application & Containers
| Tool | หน้าที่ | ใช้ในขั้นตอน |
| :--- | :--- | :--- |
| **Git** | Version control และจัดการ branch (`dev` / `main`) | Milestone 1, 5 |
| **Python 3.11+** | รันและทดสอบ `task-service` และ `status-service` (FastAPI + `pytest`) | Phase 1 |
| **Node.js 20+ (npm)** | Build และรัน `task-ui` (React + TypeScript + Vite) | Phase 1 |
| **Docker & Docker Compose** | Build container images และจำลองรันทั้งระบบพร้อม PostgreSQL ในเครื่อง | Phase 1 |
| **curl / Postman** | ยิงทดสอบ HTTP API และ `/health` endpoints | Phase 1 |

### Phase 2: Cloud, IaC & Kubernetes (DevOps Learning Path)
| Tool | หน้าที่ | ใช้ในขั้นตอน |
| :--- | :--- | :--- |
| **AWS Account & AWS CLI** | เชื่อมต่อบัญชี AWS สำหรับสร้าง resource และอัปโหลด/ดาวน์โหลด backup บน S3 | Milestone 2, 4 |
| **Terraform** | เขียนและรัน IaC (`init`, `plan`, `apply`, `destroy`) สร้าง EC2, SG, IAM, S3 | Milestone 2 |
| **Ansible** | Bootstrap EC2 แบบ idempotent รวม Docker, Jenkins, k3s, Helm และ platform charts | Milestone 3 |
| **k3s & kubectl** | Kubernetes cluster น้ำหนักเบาบน EC2 และ CLI สำหรับจัดการ/ดีบัก cluster | Milestone 3, 4 |
| **ingress-nginx + cert-manager** | รับ HTTP/HTTPS และออก Let's Encrypt certificate สำหรับ UAT/Prod | Milestone 3 |
| **ArgoCD** | GitOps CD controller สำหรับ sync manifests จาก Git ลง `uat` / `prod` | Milestone 3, 5 |
| **Helm** | Package manager สำหรับติดตั้ง ArgoCD, ESO, ingress-nginx, cert-manager และ monitoring บน k3s | Milestone 3, 6 |
| **Cloudflare DNS** | ชี้ `uat.<domain>` และ `app.<domain>` ไปยัง EC2/ingress-nginx | Milestone 3 |

### Phase 3: CI/CD, DevSecOps & Observability
| Tool | หน้าที่ | ใช้ในขั้นตอน |
| :--- | :--- | :--- |
| **Docker Hub Account** | Registry สำหรับเก็บและดึง container images | Milestone 5 |
| **Jenkins** | Automation server สำหรับรัน CI pipeline ตาม `Jenkinsfile` | Milestone 5 |
| **Gitleaks** | Secret scanner ป้องกันการหลุด credential/token ใน Git commit | Milestone 5 |
| **Trivy** | Vulnerability scanner สำหรับตรวจสอบช่องโหว่ใน dependency และ Docker image | Milestone 5 |
| **Prometheus + Loki + Alloy + Grafana** | เก็บ Metrics, Logs, ทำ Dashboard และส่ง Alert เข้า **Discord Webhook** | Milestone 6 |
