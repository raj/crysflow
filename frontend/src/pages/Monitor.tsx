import React, { useEffect, useState } from "react";
import { api, type RunSummary } from "../api/client";

export default function Monitor() {
  const [runs, setRuns] = useState<RunSummary[]>([]);
  const [statusFilter, setStatusFilter] = useState("");
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    api
      .listRuns(undefined, statusFilter || undefined)
      .then((r) => setRuns(r.runs))
      .catch((e) => setError(String(e)));
  }, [statusFilter]);

  return (
    <div style={{ padding: 24, fontFamily: "system-ui, sans-serif", maxWidth: 1000, margin: "0 auto" }}>
      <h1 style={{ fontSize: 22 }}>Monitor</h1>
      {error && <div style={{ color: "#b91c1c" }}>{error}</div>}
      <div style={{ marginBottom: 12 }}>
        <select value={statusFilter} onChange={(e) => setStatusFilter(e.target.value)}>
          <option value="">All statuses</option>
          <option value="success">success</option>
          <option value="error">error</option>
          <option value="cancelled">cancelled</option>
          <option value="running">running</option>
        </select>
      </div>
      <table style={{ width: "100%", borderCollapse: "collapse", fontSize: 13 }}>
        <thead>
          <tr>
            <th style={{ textAlign: "left", padding: 6 }}>Run</th>
            <th style={{ textAlign: "left", padding: 6 }}>Flow</th>
            <th style={{ textAlign: "left", padding: 6 }}>Status</th>
            <th style={{ textAlign: "left", padding: 6 }}>Tokens in/out</th>
            <th style={{ textAlign: "left", padding: 6 }}>Started</th>
          </tr>
        </thead>
        <tbody>
          {runs.map((r) => (
            <tr key={r.id} style={{ borderTop: "1px solid #e5e7eb" }}>
              <td style={{ padding: 6, fontFamily: "monospace" }}>{r.id.slice(0, 8)}…</td>
              <td style={{ padding: 6 }}>{r.flow_id}</td>
              <td style={{ padding: 6 }}>{r.status}</td>
              <td style={{ padding: 6 }}>{r.tokens_in} / {r.tokens_out}</td>
              <td style={{ padding: 6 }}>{r.started_at ?? ""}</td>
            </tr>
          ))}
        </tbody>
      </table>
      {runs.length === 0 && <div style={{ color: "#6b7280" }}>No runs recorded yet.</div>}
    </div>
  );
}
