from fastapi import APIRouter, Depends

from app.core.config import Settings, get_settings
from app.schemas.summary import StatusSummary
from app.services.summary_service import SummaryService
from app.shared.response import SuccessResponse

router = APIRouter(prefix="/api/v1/summary", tags=["Summary"])


def get_summary_service(settings: Settings = Depends(get_settings)) -> SummaryService:
    return SummaryService(
        task_service_url=settings.task_service_url,
        timeout_seconds=settings.request_timeout_seconds,
    )


@router.get("", response_model=SuccessResponse[StatusSummary])
async def get_summary(
    service: SummaryService = Depends(get_summary_service),
) -> SuccessResponse[StatusSummary]:
    summary = await service.get_summary()
    return SuccessResponse(message="Summary fetched", data=summary)
