import { ApiErrorBody, ApiSuccess, StatusSummary, Task, TaskStatus } from "../types/task";

const AUTH_KEY = "taskpulse-auth";

export function isLoggedIn(): boolean {
  return sessionStorage.getItem(AUTH_KEY) !== null;
}

// nginx checks the credentials; the UI only keeps the header it accepted.
export async function login(username: string, password: string): Promise<void> {
  const auth = `Basic ${btoa(`${username}:${password}`)}`;
  const response = await fetch("/api/v1/summary", { headers: { Authorization: auth } });
  if (!response.ok) {
    throw new Error(response.status === 401 ? "Wrong username or password" : `Login failed (${response.status})`);
  }
  sessionStorage.setItem(AUTH_KEY, auth);
}

async function requestJson<T>(url: string, init?: RequestInit): Promise<T> {
  const response = await fetch(url, {
    ...init,
    headers: {
      "Content-Type": "application/json",
      Authorization: sessionStorage.getItem(AUTH_KEY) ?? "",
      ...(init?.headers ?? {}),
    },
  });

  if (response.status === 401) {
    sessionStorage.removeItem(AUTH_KEY);
    window.location.reload();
  }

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
