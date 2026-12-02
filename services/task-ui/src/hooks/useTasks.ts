import { useCallback, useEffect, useState } from "react";
import { createTask, deleteTask, fetchSummary, fetchTasks, updateTaskStatus } from "../api/client";
import { StatusSummary, Task, TaskStatus } from "../types/task";

const EMPTY_SUMMARY: StatusSummary = { todo: 0, in_progress: 0, done: 0, total: 0 };

export function useTasks() {
  const [tasks, setTasks] = useState<Task[]>([]);
  const [summary, setSummary] = useState<StatusSummary>(EMPTY_SUMMARY);
  const [filter, setFilter] = useState<TaskStatus | undefined>(undefined);
  const [loading, setLoading] = useState<boolean>(true);
  const [error, setError] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const [taskList, summaryData] = await Promise.all([fetchTasks(filter), fetchSummary()]);
      setTasks(taskList);
      setSummary(summaryData);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to load tasks");
    } finally {
      setLoading(false);
    }
  }, [filter]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const addTask = async (title: string, description: string) => {
    setError(null);
    try {
      await createTask({ title, description: description || undefined });
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to create task");
    }
  };

  const changeStatus = async (id: number, status: TaskStatus) => {
    setError(null);
    try {
      await updateTaskStatus(id, status);
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to update task");
    }
  };

  const removeTask = async (id: number) => {
    setError(null);
    try {
      await deleteTask(id);
      await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Failed to delete task");
    }
  };

  return {
    tasks,
    summary,
    filter,
    setFilter,
    loading,
    error,
    addTask,
    changeStatus,
    removeTask,
    refresh,
  };
}
