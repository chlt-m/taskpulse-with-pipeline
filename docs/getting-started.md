# ทดลอง TaskPulse บนเครื่อง

คู่มือนี้สำหรับการทดลองในเครื่องที่เชื่อถือได้ ไม่ใช่ขั้นตอนติดตั้ง production และไม่จำเป็นต้องสร้าง AWS resources

## สิ่งที่ต้องมี

- Git, Docker Engine/Desktop และ Docker Compose plugin
- พอร์ต 3000, 8000 และ 8001 ว่าง และพื้นที่สำหรับ images และ PostgreSQL volume

คำสั่งด้านล่างรันจาก root ของ repository โดยใช้ PowerShell หรือ shell ที่รองรับ Docker Compose:

```sh
docker compose up -d --build
docker compose ps
```

เปิด `http://localhost:3000` ค่า login ทดสอบอยู่ใน [Nginx configuration](../services/task-ui/nginx.conf) และใช้สำหรับ demo เท่านั้น UI เรียก API ผ่าน Nginx; หาก service ยังเริ่มไม่เสร็จให้รอสักครู่แล้วตรวจ:

```sh
docker compose logs task-service status-service task-ui
```

Compose มีค่าเริ่มต้นสำหรับ local development และสามารถกำหนด environment ผ่าน `.env` ได้ หากต้องการปรับค่า ให้สร้างจาก `.env.example` เฉพาะเมื่อยังไม่มี `.env` และตรวจค่าก่อนใช้งาน **อย่าเขียนทับ `.env` ที่มีอยู่หรือ commit ไฟล์จริง** การเปลี่ยนค่า database ภายหลังไม่จำเป็นต้องเปลี่ยน credentials ใน PostgreSQL volume ที่สร้างไว้แล้ว

## ทดลอง API

เมื่อ containers พร้อม สามารถตรวจ `http://localhost:8000/health` และ `http://localhost:8001/health` หรือดู OpenAPI ที่ `http://localhost:8000/docs` และ `http://localhost:8001/docs`

- `GET /api/v1/tasks`, `POST /api/v1/tasks`
- `PATCH /api/v1/tasks/{id}`, `DELETE /api/v1/tasks/{id}`
- `GET /api/v1/summary`

พอร์ต backend ที่ Compose เปิดไว้เข้าถึง API ได้โดยตรงโดยไม่ผ่าน login ของ Nginx อย่าใช้บน host หรือเครือข่ายที่ไม่เชื่อถือ

## หยุดใช้งาน

```sh
docker compose down
```

คำสั่งนี้หยุดและลบ containers และ network ของ Compose แต่เก็บ named volume ของ PostgreSQL ไว้ อย่าใช้ `down --volumes` หากยังต้องการข้อมูล เพราะจะลบ volume ของ Compose ด้วย

## นำระบบ cloud กลับมาใช้งาน

เริ่มจากอ่าน [สถาปัตยกรรม](architecture.md), source ของ Terraform และ Ansible รวมถึง [workflow](../.github/workflows/terraform.yml) และ [Jenkinsfile](../Jenkinsfile) ก่อนสร้าง resource ใหม่ ค่าตัวอย่างและชื่อ resource เดิมอาจใช้ไม่ได้อีก การตั้งค่า cloud มีค่าใช้จ่าย และคำสั่ง apply, destroy, sync หรือ restore อาจกระทบข้อมูลจริง
