import { Task, TaskStatus } from "../types/task";

interface Props {
  tasks: Task[];
  loading: boolean;
  onStatusChange: (id: number, status: TaskStatus) => Promise<void>;
  onDelete: (id: number) => Promise<void>;
}

const STATUS_LABELS: Record<TaskStatus, string> = {
  todo: "To Do",
  in_progress: "In Progress",
  done: "Done",
};

export function TaskList({ tasks, loading, onStatusChange, onDelete }: Props) {
  if (loading && tasks.length === 0) {
    return <p className="muted">Loading tasks...</p>;
  }

  if (tasks.length === 0) {
    return <p className="muted">No tasks found. Create one above!</p>;
  }

  return (
    <ul className="task-list">
      {tasks.map((task) => (
        <li key={task.id} className="task-item">
          <div className="task-content">
            <h3>{task.title}</h3>
            {task.description && <p>{task.description}</p>}
          </div>
          <div className="task-actions">
            <select
              aria-label={`Status for ${task.title}`}
              value={task.status}
              onChange={(e) => void onStatusChange(task.id, e.target.value as TaskStatus)}
            >
              {(Object.keys(STATUS_LABELS) as TaskStatus[]).map((status) => (
                <option key={status} value={status}>
                  {STATUS_LABELS[status]}
                </option>
              ))}
            </select>
            <button
              type="button"
              className="btn-danger"
              onClick={() => void onDelete(task.id)}
            >
              Delete
            </button>
          </div>
        </li>
      ))}
    </ul>
  );
}
