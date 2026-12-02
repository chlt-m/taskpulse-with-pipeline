from pydantic import BaseModel


class StatusSummary(BaseModel):
    """Aggregated counts of tasks by status."""

    todo: int = 0
    in_progress: int = 0
    done: int = 0
    total: int = 0
