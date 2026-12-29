# DevOps Portfolio Project — Execution Plan

## Objective
ออกแบบและสร้างระบบ CI/CD + GitOps + DevSecOps + Observability บนโครงสร้างพื้นฐานประหยัดงบ (EC2 เครื่องเดียว + Amazon S3 + Docker Hub + k3s) แยกสภาพแวดล้อม UAT และ Prod ชัดเจน เพื่อใช้เป็นผลงานพอร์ตโฟลิโอและฝึกปฏิบัติจริงสำหรับตำแหน่งสาย DevOps

## Scope & Architecture Summary
- **Frontend:** React + TypeScript (Serve ผ่าน Nginx)
- **Backend Microservices:** Python (FastAPI / Flask) อย่างน้อย 2 services + `/health` endpoint
- **Database:** PostgreSQL บน cluster/server เดียวกัน + Persistent Storage + Backup ขึ้น S3 + Manual Restore Drill
- **IaC:** Terraform (สร้าง EC2, Security Group, IAM Role, S3 Buckets, และ AWS SSM Parameter Store ถ้าใช้ ESO) โดยเก็บ `terraform.tfstate` บน S3
- **CI & DevSecOps:** Jenkins (branch `dev` deploy UAT และ `main` deploy Prod, สแกน Secret ด้วย Gitleaks, สแกน Image ด้วย Trivy, Push image ไป Docker Hub, อัปเดต tag ใน GitOps repo)
- **CD (GitOps) & Ingress:** ArgoCD + k3s + Kustomize (`uat` / `prod`) + ingress-nginx, cert-manager และ Let's Encrypt HTTPS พร้อม Namespace Isolation (`ResourceQuota`, `NetworkPolicy`) และ GitOps Secret Management (ESO + SSM)
- **Observability:** Prometheus + Loki + Grafana แจ้งเตือนเข้า Discord Webhook

---

## Milestones & Tasks

### Milestone 1: Local App & Containerization
> ดูรายละเอียดขั้นตอนการสร้างตัวแอปพลิเคชันทั้งหมดแยกไว้ที่ [`plan_application.md`](./plan_application.md)

- [ ] สร้าง Repo (`app-repo` และ `infra-gitops-repo`) *(ทำเองเมื่อพร้อมเริ่ม DevOps/Git flow)*
- [x] พัฒนา Frontend (React + TS) และ Microservices (Python FastAPI 2 ตัว: `task-service`, `status-service`) พร้อม `/health` endpoint (ตาม `plan_application.md`)
- [x] ทดสอบรันทั้งระบบด้วย `docker compose` บนเครื่อง local
- [x] ปรับ `Dockerfile` ให้ใช้ base image ขนาดเล็ก (multi-stage build) และรันด้วย non-root user

### Milestone 2: AWS Infrastructure via Terraform
- [ ] สร้าง S3 Bucket สำหรับเก็บ Terraform State (เปิด Versioning) และ Bucket สำหรับเก็บ DB Backup (ตั้ง Lifecycle ลบไฟล์เก่า)
- [ ] เขียน Terraform สร้าง EC2 (`t3.medium`), Security Group (จำกัดพอร์ตและ IP) และ IAM Instance Profile สำหรับเข้าถึง S3
- [ ] รัน `terraform init`, `plan`, `apply` และทดสอบ `destroy` / `apply` ซ้ำได้โดยไม่มี error

### Milestone 3: Kubernetes (k3s), ArgoCD & Ingress
- [ ] ใช้ Ansible (`infra/ansible/site.yml`) ตั้งค่า swap และติดตั้ง Docker, Jenkins, scanners, k3s, Helm และ platform charts
- [ ] ปิด Traefik ของ k3s; ให้ ingress-nginx รับ HTTP/HTTPS บนพอร์ต 80/443
- [ ] สร้าง Namespace (`uat`, `prod`, `cicd`, `argocd`, `monitoring`, `ingress-nginx`, `cert-manager`, `external-secrets`)
- [ ] เพิ่ม Namespace Isolation (`ResourceQuota`, `LimitRange`, `NetworkPolicy`) โดยอนุญาต ingress-nginx และ monitoring
- [ ] เชื่อม ArgoCD กับ GitOps apps ของ cluster, UAT และ Prod
- [ ] ตั้ง ClusterIssuer ของ Let's Encrypt staging/prod และ Ingress TLS สำหรับ `uat.<domain>` กับ `app.<domain>`
- [ ] ตั้ง Cloudflare DNS records ให้ `uat.<domain>` และ `app.<domain>` ชี้ไปยัง EC2; เริ่มทดสอบ TLS ด้วย Let's Encrypt staging ก่อนเปลี่ยนเป็น prod

### Milestone 4: Database, Secrets/Config & Backup/Restore
- [ ] จัดการ Config แบบ Best Practice: แยก overlay (`uat` vs `prod`) ด้วย Kustomize `configMapGenerator` (auto-rollout Pod เมื่อ config เปลี่ยน) และ inject ผ่าน `env[].valueFrom` เฉพาะ key ที่แต่ละ service ใช้ (แทน `envFrom` เหมาหมด)
- [ ] จัดการ Secret แบบ GitOps Best Practice: ใช้ **External Secrets Operator (ESO) + AWS SSM Parameter Store** *(Standard tier ฟรี)* หรือ **Bitnami Sealed Secrets** แทนการ `kubectl create secret` มือ พร้อมจำกัดสิทธิ์ RBAC ในการอ่าน `Secret`
- [ ] สร้าง Docker Hub read-only image pull secret ใน UAT/Prod ผ่าน ESO + SSM
- [ ] Deploy PostgreSQL พร้อม PersistentVolumeClaim (PVC) และทดสอบ restart pod ข้อมูลไม่หาย
- [ ] สร้างสคริปต์ `backup.sh` (`pg_dump` -> gzip -> `aws s3 cp`) ตั้ง schedule รันอัตโนมัติ
- [ ] สร้างสคริปต์ `restore.sh` แบบ manual และทดสอบซ้อมกู้คืนข้อมูล (DR Drill)

### Milestone 5: Jenkins CI/DevSecOps & GitOps Loop
- [ ] ติดตั้ง Jenkins และตั้งค่า credentials (Docker Hub, Git)
- [ ] เขียน `Jenkinsfile` แยก flow ตาม branch (`dev` → UAT / `main` → Prod)
- [ ] ผูกขั้นตอน Gitleaks (secret scan) และ Trivy (vulnerability scan) ใน pipeline
- [ ] ให้ Jenkins อัปเดต image tag ใน GitOps repo โดยไม่ trigger pipeline ซ้ำ แล้วให้ ArgoCD sync ขึ้น cluster อัตโนมัติ
- [ ] ทดสอบ Rollback ผ่าน Git revert และยืนยันว่าระบบกลับสู่เวอร์ชันก่อนหน้าได้

### Milestone 6: Monitoring, Alerting & Documentation
- [ ] ติดตั้ง Prometheus, Loki, Grafana Alloy และ Grafana ผ่าน ArgoCD (จำกัด resource และตั้ง retention ให้เหมาะกับเครื่องเดียว)
- [ ] จัดการ Grafana credentials และ Discord Webhook ผ่าน ESO + SSM; provision alert rules ใน Git
- [ ] เพิ่ม `/metrics` และ ServiceMonitor/PodMonitor สำหรับ metrics ของ application services
- [ ] ทดสอบจำลองเหตุการณ์ผิดปกติเพื่อยืนยันว่า alert เด้งเข้า Discord จริง
- [ ] จัดทำ `README.md`, Architecture Diagram และบันทึก Troubleshooting Log ที่เจอระหว่างทำ

> UAT และ Prod อยู่บน EC2/k3s เครื่องเดียวกัน โดย `dev` deploy เข้า namespace `uat` และ `main` เข้า namespace `prod`. Docker, Jenkins และ k3s ต้อง enable เป็น systemd services เพื่อให้กลับมาทำงานเองหลัง stop/start EC2.