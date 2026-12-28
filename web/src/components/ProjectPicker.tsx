import type { Project } from "../types";

interface Props {
  projects: Project[];
  selected: number[];
  onChange: (ids: number[]) => void;
  label: string;
}

/** Toggle chips to choose zero, one or several projects. */
export default function ProjectPicker({ projects, selected, onChange, label }: Props) {
  if (projects.length === 0) return null;
  const toggle = (id: number) =>
    onChange(selected.includes(id) ? selected.filter((x) => x !== id) : [...selected, id]);
  return (
    <div className="chip-picker" role="group" aria-label={label}>
      <span className="muted small-text">{label}</span>
      {projects.map((project) => {
        const on = selected.includes(project.id);
        return (
          <button
            key={project.id}
            type="button"
            className={on ? "chip on" : "chip"}
            aria-pressed={on}
            onClick={() => toggle(project.id)}
          >
            {on && <span aria-hidden>✓ </span>}
            {project.name}
          </button>
        );
      })}
    </div>
  );
}
