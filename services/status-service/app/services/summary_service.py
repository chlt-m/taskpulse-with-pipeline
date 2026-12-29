import httpx

from app.schemas.summary import StatusSummary
from app.shared.exceptions import UpstreamServiceError


class SummaryService:
    """Computes task status summary from task-service."""

    def __init__(self, task_service_url: str, timeout_seconds: float = 5.0) -> None:
        self.task_service_url = task_service_url.rstrip("/")
        self.timeout_seconds = timeout_seconds

    async def get_summary(self, client: httpx.AsyncClient | None = None) -> StatusSummary:
        counts = {"todo": 0, "in_progress": 0, "done": 0}
        offset = 0
        limit = 500
        total = 0

        async def _fetch_all(http_client: httpx.AsyncClient) -> None:
            nonlocal offset, total
            while True:
                try:
                    resp = await http_client.get(
                        f"{self.task_service_url}/api/v1/tasks",
                        params={"limit": limit, "offset": offset},
                    )
                    resp.raise_for_status()
                    payload = resp.json()
                except (httpx.HTTPError, ValueError) as exc:
                    raise UpstreamServiceError(f"Failed to fetch tasks from task-service: {exc}") from exc

                items = payload.get("data", [])
                for item in items:
                    status_key = item.get("status")
                    if status_key in counts:
                        counts[status_key] += 1

                meta = payload.get("meta") or {}
                total = int(meta.get("total", len(items)))
                offset += len(items)
                if not items or offset >= total:
                    break

        if client is not None:
            await _fetch_all(client)
        else:
            async with httpx.AsyncClient(timeout=self.timeout_seconds) as http_client:
                await _fetch_all(http_client)

        computed_total = counts["todo"] + counts["in_progress"] + counts["done"]
        return StatusSummary(
            todo=counts["todo"],
            in_progress=counts["in_progress"],
            done=counts["done"],
            total=computed_total,
        )
