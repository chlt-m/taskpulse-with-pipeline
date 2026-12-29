import { StatusSummary } from "../types/task";

interface Props {
  summary: StatusSummary;
}

export function SummaryCards({ summary }: Props) {
  const cards = [
    { label: "Total", value: summary.total, tone: "total" },
    { label: "To Do", value: summary.todo, tone: "todo" },
    { label: "In Progress", value: summary.in_progress, tone: "progress" },
    { label: "Done", value: summary.done, tone: "done" },
  ];

  return (
    <section className="summary-grid" aria-label="Task summary">
      {cards.map((card) => (
        <div key={card.label} className={`summary-card tone-${card.tone}`}>
          <span className="summary-label">{card.label}</span>
          <strong className="summary-value">{card.value}</strong>
        </div>
      ))}
    </section>
  );
}
