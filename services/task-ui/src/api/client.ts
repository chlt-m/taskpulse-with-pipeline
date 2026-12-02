import { ApiErrorBody, ApiSuccess, StatusSummary, Task, TaskStatus } from "../types/task";

async function requestJson<T>(url: string, init?: RequestInit): Promise<T> {
  const response = await fetch(url, {
    headers: { "Content-Type": "application/json", ...(init?.headers ?? {}) },
    ...init,
  });

  const payload = (await response.json()) as ApiSuccess<T> | ApiErrorBody;
  if (!response.ok || !payload.success) {
    const errMsg = "error" in payload ? payload.error.message : `Request failed (${response.status})`;
    throw new Error(errMsg);
  }
  return payload.data;
}

export function fetchTasks(status?: TaskStatus): Promise<Task[]> {
  const query = status ? `?status=${encodeURIComponent(status)}` : "";
  return requestJson<Task[]>(`/api/v1/tasks${query}`);
}

export function createTask(input: { title: string; description?: string }): Promise<Task> {
  return requestJson<Task>("/api/v1/tasks", {
    method: "POST",
    body: JSON.stringify(input),
  });
}

export function updateTaskStatus(id: number, status: TaskStatus): Promise<Task> {
  return requestJson<Task>(`/api/v1/tasks/${id}`, {
    method: "PATCH",
    body: JSON.stringify({ status }),
  });
}

export function deleteTask(id: number): Promise<{ id: number }> {
  return requestJson<{ id: number }>(`/api/v1/tasks/${id}`, {
    method: "DELETE",
  });
}

export function fetchSummary(): Promise<StatusSummary> {
  return requestJson<StatusSummary>("/api/v1/summary");
}
