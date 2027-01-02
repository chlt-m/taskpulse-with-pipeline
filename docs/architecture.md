# สถาปัตยกรรมและการส่งมอบ

เอกสารนี้อธิบายการออกแบบที่อยู่ใน repository ไม่ได้ยืนยันว่าบริการหรือ cloud resources ยังทำงานอยู่ infrastructure และเซิร์ฟเวอร์ที่ใช้ในโปรเจกต์เดิมถูกลบแล้ว

## เส้นทางของแอปพลิเคชัน

```text
Browser → Ingress (บน cluster) → task-ui / Nginx
                                      ├── /api/v1/tasks   → task-service → PostgreSQL
                                      └── /api/v1/summary → status-service
                                                                └── task-service → PostgreSQL
```

ใน Docker Compose เข้าหน้า UI ผ่านพอร์ต 3000 ส่วน backend มีพอร์ต 8000 และ 8001 บน host ด้วย แต่ละ backend มี `/health` และ UI มี `/healthz` สำหรับตรวจสถานะ ดูวิธีเริ่มใน [คู่มือทดลองใช้งาน](getting-started.md)

Nginx ตรวจ Basic Auth แบบกำหนดค่าคงที่เฉพาะเส้นทาง API ที่ proxy ผ่าน UI ส่วน FastAPI ไม่มี authentication ในตัว จึงไม่ควรเปิด backend หรือระบบนี้สู่เครือข่ายที่ไม่เชื่อถือ และต้องออกแบบ authentication/authorization ใหม่ก่อนใช้จริง

## Infrastructure และ GitOps

1. [Terraform bootstrap](../infra/terraform/bootstrap/) เตรียมส่วนตั้งต้นของ state และ GitHub Actions OIDC; [main stack](../infra/terraform/) กำหนด EC2, network, IAM และ S3
2. [Ansible](../infra/ansible/) เตรียม host และติดตั้ง Docker, Jenkins, k3s และ platform components รวมถึง Argo CD และ External Secrets
3. [Argo CD Applications](../infra/gitops/argocd/) ติดตาม Git; [Kustomize overlays](../infra/gitops/overlays/) แยก UAT และ production ลง Kubernetes namespaces คนละชุด
4. Ingress และ cert-manager จัดการ routing และ TLS ตาม configuration; ตรวจ DNS และ issuer ก่อนใช้งานจริง โดยค่า staging ไม่ใช่ certificate ที่ browser เชื่อถือ
5. [Monitoring](../infra/monitoring/) ใช้ Prometheus/Grafana สำหรับ metrics และ Loki/Alloy สำหรับ logs; [backup และ restore](../infra/scripts/) จัดการ PostgreSQL กับ S3

ทั้งสอง environment ใช้ host/cluster ร่วมกันตามแบบเดิม การแยก namespace ไม่เทียบเท่าการแยก infrastructure และเครื่องเดียวเป็น single point of failure

## CI/CD และการเปลี่ยนแปลง infrastructure

- [Jenkinsfile](../Jenkinsfile) กำหนด syntax checks, Gitleaks, dependency audit, unit tests และ integration tests; เมื่อเข้าเงื่อนไข publish จึง build/scan/push images และ commit image tag กลับไปยัง overlay ตาม environment
- PR เข้า `dev` หรือ `main` รันการตรวจ แต่ไม่ publish; direct push เข้า `dev` publish ได้ ส่วน `main` ตรวจความสัมพันธ์กับ merged PR ก่อน publish
- Jenkins ใส่ `[skip jenkins]` ใน commit อัปเดต image เพื่อป้องกัน pipeline วนซ้ำ ไม่ได้สั่งข้าม GitHub Actions
- [Terraform workflow](../.github/workflows/terraform.yml) ตรวจ format และ validate สำหรับ PR ที่ตรง path filter โดยไม่ใช้ AWS credentials; manual plan ใช้ AWS credentials ส่วน push เข้า `main` ที่ตรง path filter และ manual apply/destroy ใช้ environment `infra-prod`
- ตั้ง required reviewers ใน GitHub environment หากต้องการ approval ก่อน job apply/destroy; approval เกิดก่อนสร้าง plan ใน job เดียวกัน จึงไม่ใช่การอนุมัติ plan ของ run นั้นหลังตรวจแล้ว การ apply ล้มเหลวอาจเปลี่ยน resources ไปบางส่วน
- Docker Hub retention ใน Jenkins เริ่มเป็น dry-run; การลบจริงต้องตรวจรายการและหยุด deploy/rollback ระหว่าง cleanup ตามข้อจำกัดใน [สคริปต์ cleanup](../infra/scripts/dockerhub_cleanup.py)

การใช้งาน cloud ต้องตั้งค่า credentials, secrets, DNS, registry, state backend และสิทธิ์ใหม่อย่างเหมาะสม ห้ามนำค่าเดิมไปใช้โดยไม่ตรวจสอบ Cloud และ registry อาจมีค่าใช้จ่าย ตรวจสอบราคาและแผนลบทรัพยากรก่อนใช้งาน
