import { useState } from "react";
import { isLoggedIn } from "./api/client";
import { LoginForm } from "./components/LoginForm";
import { SummaryCards } from "./components/SummaryCards";
import { TaskForm } from "./components/TaskForm";
import { TaskList } from "./components/TaskList";
import { useTasks } from "./hooks/useTasks";
import { TaskStatus } from "./types/task";

const FILTERS: Array<{ label: string; value: TaskStatus | undefined }> = [
  { label: "All", value: undefined },
  { label: "To Do", value: "todo" },
  { label: "In Progress", value: "in_progress" },
  { label: "Done", value: "done" },
];

export function App() {
  const [loggedIn, setLoggedIn] = useState(isLoggedIn);
  return loggedIn ? <Dashboard /> : <LoginForm onLogin={() => setLoggedIn(true)} />;
}

function Dashboard() {
  const { tasks, summary, filter, setFilter, loading, error, addTask, changeStatus, removeTask } =
    useTasks();

  return (
    <main className="container">
      <header className="header">
        <h1>TaskPulse Mini</h1>
        <p>Lightweight Microservices Task Tracker</p>
      </header>

      <SummaryCards summary={summary} />

      {error && (
        <div className="error-banner" role="alert">
          {error}
        </div>
      )}

      <TaskForm onAdd={addTask} />

      <div className="filter-bar" role="tablist" aria-label="Filter by status">
        {FILTERS.map((item) => (
          <button
            key={item.label}
            type="button"
            className={filter === item.value ? "active" : ""}
            onClick={() => setFilter(item.value)}
          >
            {item.label}
          </button>
        ))}
      </div>

      <TaskList
        tasks={tasks}
        loading={loading}
        onStatusChange={changeStatus}
        onDelete={removeTask}
      />
    </main>
  );
}

export default App;
