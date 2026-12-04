import { useState, type FormEvent } from "react";

interface Props {
  error: string | null;
  onSubmit: (key: string) => void;
}

export default function ApiKeyForm({ error, onSubmit }: Props) {
  const [key, setKey] = useState("");

  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (key.trim()) onSubmit(key.trim());
  };

  return (
    <form className="card" onSubmit={submit}>
      <p>Enter the API key (the <code>API_KEY</code> value set on the server). It is saved in this browser.</p>
      <div className="row">
        <input
          type="password"
          placeholder="API key"
          value={key}
          onChange={(e) => setKey(e.target.value)}
          autoFocus
          aria-label="API key"
        />
        <button type="submit">Save</button>
      </div>
      {error && <p className="error" role="alert">{error}</p>}
    </form>
  );
}
