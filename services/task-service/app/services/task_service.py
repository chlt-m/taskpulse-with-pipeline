from app.models.task import Task
from app.repositories.task_repository import TaskRepository
from app.schemas.task import TaskCreate, TaskStatus, TaskUpdate
from app.shared.exceptions import BusinessRuleError, NotFoundError


class TaskService:
    """Business logic for managing tasks."""

    def __init__(self, repository: TaskRepository) -> None:
        self.repository = repository

    def list_tasks(
        self,
        status: TaskStatus | None = None,
        limit: int = 50,
        offset: int = 0,
    ) -> tuple[list[Task], int]:
        status_value = status.value if status is not None else None
        return self.repository.list_tasks(status=status_value, limit=limit, offset=offset)

    def get_task(self, task_id: int) -> Task:
        task = self.repository.get_by_id(task_id)
        if task is None:
            raise NotFoundError(f"Task {task_id} not found")
        return task

    def create_task(self, payload: TaskCreate) -> Task:
        return self.repository.create(
            title=payload.title,
            description=payload.description,
            status=payload.status.value,
        )

    def update_task(self, task_id: int, payload: TaskUpdate) -> Task:
        updates = payload.model_dump(exclude_unset=True)
        if not updates:
            raise BusinessRuleError("At least one field must be provided for update")

        task = self.get_task(task_id)
        if "title" in updates and updates["title"] is not None:
            task.title = updates["title"]
        if "description" in updates:
            task.description = updates["description"]
        if "status" in updates and updates["status"] is not None:
            task.status = TaskStatus(updates["status"]).value

        return self.repository.save(task)

    def delete_task(self, task_id: int) -> int:
        task = self.get_task(task_id)
        self.repository.delete(task)
        return task_id
