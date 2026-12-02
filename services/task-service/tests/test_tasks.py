from fastapi.testclient import TestClient


def test_health_endpoints(client: TestClient) -> None:
    res = client.get("/health")
    assert res.status_code == 200
    assert res.json() == {"status": "ok"}

    ready = client.get("/health/ready")
    assert ready.status_code == 200
    assert ready.json() == {"status": "ready"}


def test_crud_task_lifecycle(client: TestClient) -> None:
    # Create
    create_res = client.post(
        "/api/v1/tasks",
        json={"title": "  Setup CI/CD  ", "description": "Configure Jenkins"},
    )
    assert create_res.status_code == 201
    created = create_res.json()
    assert created["success"] is True
    task_id = created["data"]["id"]
    assert created["data"]["title"] == "Setup CI/CD"
    assert created["data"]["status"] == "todo"

    # List & Filter
    list_res = client.get("/api/v1/tasks")
    assert list_res.status_code == 200
    assert list_res.json()["meta"]["total"] == 1

    filtered_empty = client.get("/api/v1/tasks?status=done")
    assert filtered_empty.status_code == 200
    assert filtered_empty.json()["data"] == []

    # Update status
    patch_res = client.patch(f"/api/v1/tasks/{task_id}", json={"status": "in_progress"})
    assert patch_res.status_code == 200
    assert patch_res.json()["data"]["status"] == "in_progress"

    # Delete
    del_res = client.delete(f"/api/v1/tasks/{task_id}")
    assert del_res.status_code == 200
    assert del_res.json()["data"] == {"id": task_id}

    # Verify deleted -> 404
    patch_deleted = client.patch(f"/api/v1/tasks/{task_id}", json={"status": "done"})
    assert patch_deleted.status_code == 404
    assert patch_deleted.json()["error"]["code"] == "NOT_FOUND"


def test_validation_and_empty_patch(client: TestClient) -> None:
    bad_create = client.post("/api/v1/tasks", json={"title": "   ", "extra_field": 1})
    assert bad_create.status_code == 422
    assert bad_create.json()["error"]["code"] == "VALIDATION_ERROR"

    created = client.post("/api/v1/tasks", json={"title": "Task A"}).json()["data"]
    empty_patch = client.patch(f"/api/v1/tasks/{created['id']}", json={})
    assert empty_patch.status_code == 400
    assert empty_patch.json()["error"]["code"] == "BUSINESS_RULE_ERROR"
