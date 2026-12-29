import os
import uuid

import httpx


TASK_SERVICE_URL = os.getenv("TASK_SERVICE_URL", "http://task-service:8000")
STATUS_SERVICE_URL = os.getenv("STATUS_SERVICE_URL", "http://status-service:8001")


def test_postgres_persistence_and_service_api_flow() -> None:
    title = f"CI integration {uuid.uuid4()}"

    with (
        httpx.Client(base_url=TASK_SERVICE_URL, timeout=10) as task_client,
        httpx.Client(base_url=STATUS_SERVICE_URL, timeout=10) as status_client,
    ):
        ready = task_client.get("/health/ready")
        assert ready.status_code == 200
        assert ready.json() == {"status": "ready"}

        created = task_client.post(
            "/api/v1/tasks",
            json={"title": title, "description": "PostgreSQL and API integration check"},
        )
        assert created.status_code == 201
        task_id = created.json()["data"]["id"]

        try:
            updated = task_client.patch(
                f"/api/v1/tasks/{task_id}",
                json={"status": "in_progress"},
            )
            assert updated.status_code == 200

            listed = task_client.get(
                "/api/v1/tasks",
                params={"status": "in_progress", "limit": 1000},
            )
            assert listed.status_code == 200
            assert any(task["id"] == task_id for task in listed.json()["data"])

            summary_response = status_client.get("/api/v1/summary")
            assert summary_response.status_code == 200
            summary = summary_response.json()["data"]
            assert summary["in_progress"] == listed.json()["meta"]["total"]
            assert summary["total"] >= 1
        finally:
            deleted = task_client.delete(f"/api/v1/tasks/{task_id}")
            assert deleted.status_code == 200
