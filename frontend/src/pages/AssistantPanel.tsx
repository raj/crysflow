import React, { useState } from "react";
import { useEditorStore } from "../store/editorStore";
import type { FlowDocument } from "../api/flowTypes";
import { api } from "../api/client";

interface DraftResponse {
  patch: FlowDocument | null;
  issues: Array<{ severity: string; code: string; message: string }>;
  source: string | null;
}

export default function AssistantPanel() {
  const flow = useEditorStore((s) => s.flow);
  const setFlow = useEditorStore((s) => s.setFlow);
  const apiKey = useEditorStore((s) => s.apiKey);
  const [prompt, setPrompt] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [lastDraft, setLastDraft] = useState<DraftResponse | null>(null);

  const draft = async () => {
    if (!prompt.trim()) return;
    setBusy(true);
    setError(null);
    try {
      const res = await fetch("/api/v1/assistant/draft", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          ...(apiKey ? { "x-api-key": apiKey } : {}),
        },
        body: JSON.stringify({ prompt, current_flow: flow ?? undefined }),
      });
      const text = await res.text();
      if (!res.ok) throw new Error(`draft failed (${res.status}): ${text.slice(0, 200)}`);
      setLastDraft(JSON.parse(text) as DraftResponse);
    } catch (e) {
      setError(String(e));
    } finally {
      setBusy(false);
    }
  };

  const apply = () => {
    if (lastDraft?.patch) {
      setFlow(lastDraft.patch);
      setLastDraft(null);
    }
  };

  return (
    <div style={{ padding: 12, borderLeft: "1px solid #e5e7eb", width: 340, overflowY: "auto", fontFamily: "system-ui, sans-serif", fontSize: 13 }}>
      <div style={{ fontWeight: 600, marginBottom: 8 }}>Assistant</div>
      <div style={{ color: "#6b7280", marginBottom: 8 }}>
        Describe a flow (“RAG pipeline”, “webhook agent”, “custom component”…) — a validated
        graph patch (or component source) comes back ready to apply.
      </div>
      <textarea
        value={prompt}
        onChange={(e) => setPrompt(e.target.value)}
        rows={3}
        placeholder="Build a RAG pipeline with Qdrant…"
        style={{ width: "100%", padding: 8, marginBottom: 8 }}
      />
      <button type="button" onClick={() => void draft()} disabled={busy || !prompt.trim()}>
        {busy ? "Drafting…" : "Draft with assistant"}
      </button>
      {error && <div style={{ color: "#b91c1c", marginTop: 8 }}>{error}</div>}

      {lastDraft && (
        <div style={{ marginTop: 12, display: "grid", gap: 8 }}>
          {lastDraft.patch && (
            <>
              <div>Patch: <b>{lastDraft.patch.name}</b> ({lastDraft.patch.data.nodes.length} nodes)</div>
              {lastDraft.issues.length > 0 && (
                <div style={{ color: "#b45309" }}>
                  {lastDraft.issues.map((i, idx) => (
                    <div key={idx}>{i.severity}: {i.code} — {i.message}</div>
                  ))}
                </div>
              )}
              <button type="button" onClick={apply}>Apply patch to canvas</button>
            </>
          )}
          {lastDraft.source && (
            <>
              <div>Component source (send to Custom components → compile):</div>
              <pre style={{ background: "#f9fafb", border: "1px solid #e5e7eb", padding: 8, overflow: "auto", fontSize: 11, maxHeight: 260 }}>
                {lastDraft.source}
              </pre>
              <button
                type="button"
                onClick={async () => {
                  try {
                    const res = await fetch("/api/v1/custom-components/compile", {
                      method: "POST",
                      headers: { "Content-Type": "application/json", ...(apiKey ? { "x-api-key": apiKey } : {}) },
                      body: JSON.stringify({ source: lastDraft.source, runtime: "wasm" }),
                    });
                    const body = await res.json().catch(() => null);
                    setError(res.ok ? `Compiled: ${JSON.stringify(body).slice(0, 160)}` : `Compile failed (${res.status})`);
                  } catch (e) {
                    setError(String(e));
                  }
                }}
              >
                Compile as custom component
              </button>
            </>
          )}
        </div>
      )}
    </div>
  );
}
