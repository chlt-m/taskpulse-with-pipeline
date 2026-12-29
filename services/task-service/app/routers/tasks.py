from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.repositories.task_repository import TaskRepository
from app.schemas.task import TaskCreate, TaskOut, TaskStatus, TaskUpdate
from app.services.task_service import TaskService
from app.shared.response import PaginationMeta, SuccessResponse

router = APIRouter(prefix="/api/v1/tasks", tags=["Tasks"])


def get_task_service(db: Session = Depends(get_db)) -> TaskService:
    return TaskService(TaskRepository(db))


@router.get("", response_model=SuccessResponse[list[TaskOut]])
def list_tasks(
    status_filter: TaskStatus | None = Query(default=None, alias="status"),
    limit: int = Query(default=50, ge=1, le=1000),
    offset: int = Query(default=0, ge=0),
    service: TaskService = Depends(get_task_service),
) -> SuccessResponse[list[TaskOut]]:
    items, total = service.list_tasks(status=status_filter, limit=limit, offset=offset)
    return SuccessResponse(
        message="Tasks fetched",
        data=[TaskOut.model_validate(item) for item in items],
        meta=PaginationMeta(total=total, limit=limit, offset=offset),
    )


@router.post("", response_model=SuccessResponse[TaskOut], status_code=status.HTTP_201_CREATED)
def create_task(
    payload: TaskCreate,
    service: TaskService = Depends(get_task_service),
) -> SuccessResponse[TaskOut]:
    task = service.create_task(payload)
    return SuccessResponse(message="Task created", data=TaskOut.model_validate(task))


@router.patch("/{task_id}", response_model=SuccessResponse[TaskOut])
def update_task(
    task_id: int,
    payload: TaskUpdate,
    service: TaskService = Depends(get_task_service),
) -> SuccessResponse[TaskOut]:
    task = service.update_task(task_id, payload)
    return SuccessResponse(message="Task updated", data=TaskOut.model_validate(task))


@router.delete("/{task_id}", response_model=SuccessResponse[dict[str, int]])
def delete_task(
    task_id: int,
    service: TaskService = Depends(get_task_service),
) -> SuccessResponse[dict[str, int]]:
    deleted_id = service.delete_task(task_id)
    return SuccessResponse(message="Task deleted", data={"id": deleted_id})
