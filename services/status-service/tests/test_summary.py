import httpx
from fastapi.testclient import TestClient

from app.main import app
from app.routers.summary import get_summary_service
from app.schemas.summary import StatusSummary
from app.services.summary_service import SummaryService
from app.shared.exceptions import UpstreamServiceError


def test_health() -> None:
    client = TestClient(app)
    res = client.get("/health")
    assert res.status_code == 200
    assert res.json() == {"status": "ok"}


def test_summary_aggregation_with_mock_transport() -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        assert request.url.path == "/api/v1/tasks"
        return httpx.Response(
            200,
            json={
                "success": True,
                "message": "Tasks fetched",
                "data": [
                    {"id": 1, "status": "todo"},
                    {"id": 2, "status": "todo"},
                    {"id": 3, "status": "in_progress"},
                    {"id": 4, "status": "done"},
                ],
                "meta": {"total": 4, "limit": 500, "offset": 0},
            },
        )

    transport = httpx.MockTransport(handler)
    service = SummaryService("http://task-service:8000")

    import asyncio

    async def run() -> StatusSummary:
        async with httpx.AsyncClient(transport=transport) as http_client:
            return await service.get_summary(client=http_client)

    summary = asyncio.run(run())
    assert summary.todo == 2
    assert summary.in_progress == 1
    assert summary.done == 1
    assert summary.total == 4


def test_summary_endpoint_upstream_failure() -> None:
    class FailingService(SummaryService):
        async def get_summary(self, client: httpx.AsyncClient | None = None) -> StatusSummary:
            raise UpstreamServiceError("task-service down")

    app.dependency_overrides[get_summary_service] = lambda: FailingService("http://task-service:8000")
    try:
        client = TestClient(app)
        res = client.get("/api/v1/summary")
        assert res.status_code == 502
        assert res.json()["error"]["code"] == "UPSTREAM_UNAVAILABLE"
    finally:
        app.dependency_overrides.clear()
