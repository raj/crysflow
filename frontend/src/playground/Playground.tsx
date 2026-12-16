import React, { useMemo, useRef, useState } from "react";
import { useEditorStore } from "../store/editorStore";
import { api, ApiError } from "../api/client";

interface ChatMessage {
  role: "user" | "assistant" | "system";
  text: string;
  tools?: string[];
}

interface RunEventLine {
  kind: string;
  vertex_id?: string;
  data?: Record<string, unknown>;
}

interface MemoryMessage {
  role: string;
  content: string;
}

async function streamRun(
  flowId: string,
  payload: Record<string, unknown>,
  apiKey: string,
  onEvent: (event: RunEventLine) => void,
): Promise<void> {
  const res = await fetch(`/api/v1/run/${flowId}/stream`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      ...(apiKey ? { "x-api-key": apiKey } : {}),
    },
    body: JSON.stringify(payload),
  });
  if (!res.ok || !res.body) {
    const text = await res.text().catch(() => "");
    throw new Error(`run failed (${res.status}): ${text.slice(0, 200)}`);
  }
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  const dispatch = (line: string) => {
    if (!line.startsWith("data:")) return;
    try {
      onEvent(JSON.parse(line.slice(5)) as RunEventLine);
    } catch {
      // ignore keep-alive / partial lines
    }
  };
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    const lines = buffer.split("\n");
    buffer = lines.pop() ?? "";
    for (const line of lines) dispatch(line);
  }
  buffer += decoder.decode();
  if (buffer.trim()) dispatch(buffer);
}

function ArtifactView({ value }: { value: unknown }) {
  if (typeof value === "string") {
    if (value.startsWith("data:image/")) {
      return <img src={value} alt="artifact" style={{ maxWidth: 320, borderRadius: 8 }} />;
    }
    return <span>{value}</span>;
  }
  if (Array.isArray(value)) {
    return (
      <table style={{ borderCollapse: "collapse", fontSize: 12 }}>
        <tbody>
          {value.slice(0, 20).map((row, i) => (
            <tr key={i}>
              <td style={{ border: "1px solid #e5e7eb", padding: "2px 6px" }}>
                {typeof row === "object" && row !== null ? JSON.stringify(row) : String(row)}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    );
  }
  return (
    <pre style={{ margin: 0, fontSize: 12, maxHeight: 220, overflow: "auto" }}>
      {JSON.stringify(value, null, 2)}
    </pre>
  );
}

export default function Playground() {
  const flowId = useEditorStore((s) => s.flowId);
  const flow = useEditorStore((s) => s.flow);
  const apiKey = useEditorStore((s) => s.apiKey);
  const setApiKey = useEditorStore((s) => s.setApiKey);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [showMemory, setShowMemory] = useState(false);
  const [memory, setMemory] = useState<MemoryMessage[]>([]);
  const [showTweaks, setShowTweaks] = useState(false);
  const [tweakDraft, setTweakDraft] = useState<Record<string, string>>({});
  const [attachments, setAttachments] = useState<File[]>([]);
  const sessionId = useRef(`session-${Math.random().toString(36).slice(2, 10)}`);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  const lastFlowId = useRef<string | null>(null);
  if (flowId !== lastFlowId.current) {
    lastFlowId.current = flowId;
    sessionId.current = `session-${Math.random().toString(36).slice(2, 10)}`;
    if (messages.length > 0) setMessages([]);
    if (error) setError(null);
  }

  const tweakableNodes = useMemo(
    () => (flow?.data.nodes ?? []).filter((n) => n.type === "genericNode"),
    [flow],
  );

  const authHeaders = (): Record<string, string> =>
    apiKey ? { "x-api-key": apiKey } : {};

  const loadMemory = async () => {
    if (!flowId) return;
    const res = await fetch(`/api/v1/run/${flowId}/memory?session_id=${encodeURIComponent(sessionId.current)}`, {
      headers: authHeaders(),
    });
    if (!res.ok) throw new Error(`memory load failed (${res.status})`);
    const body = await res.json();
    setMemory((body.messages ?? []) as MemoryMessage[]);
  };

  const saveMemory = async () => {
    if (!flowId) return;
    const res = await fetch(`/api/v1/run/${flowId}/memory?session_id=${encodeURIComponent(sessionId.current)}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", ...authHeaders() },
      body: JSON.stringify({ messages: memory }),
    });
    if (!res.ok) throw new Error(`memory save failed (${res.status})`);
  };

  const clearMemory = async () => {
    if (!flowId) return;
    await fetch(`/api/v1/run/${flowId}/memory?session_id=${encodeURIComponent(sessionId.current)}`, {
      method: "DELETE",
      headers: authHeaders(),
    });
    setMemory([]);
  };

  const uploadAttachments = async (): Promise<string[]> => {
    if (!flowId || attachments.length === 0) return [];
    const names: string[] = [];
    for (const file of attachments) {
      const content = await file.text();
      const res = await fetch(`/api/v1/flows/${flowId}/files`, {
        method: "POST",
        headers: { "Content-Type": "application/json", ...authHeaders() },
        body: JSON.stringify({ name: file.name, content }),
      });
      if (!res.ok) throw new Error(`upload failed for ${file.name} (${res.status})`);
      names.push(file.name);
    }
    return names;
  };

  const buildTweaks = (): Record<string, Record<string, unknown>> | undefined => {
    const tweaks: Record<string, Record<string, unknown>> = {};
    for (const [nodeId, raw] of Object.entries(tweakDraft)) {
      if (!raw.trim()) continue;
      try {
        tweaks[nodeId] = JSON.parse(raw) as Record<string, unknown>;
      } catch {
        // keep the draft; surfaced on send failure
        tweaks[nodeId] = { _raw: raw };
      }
    }
    return Object.keys(tweaks).length ? tweaks : undefined;
  };

  const send = async () => {
    if (!flowId || busy) return;
    if (!input.trim() && attachments.length === 0) return;
    const text = input;
    setInput("");
    setError(null);
    setMessages((m) => [...m, { role: "user", text: text || "(attachment)" }]);
    setBusy(true);

    let assistant = "";
    const tools: string[] = [];
    const appendAssistant = () => {
      setMessages((m) => {
        const copy = [...m];
        const last = copy[copy.length - 1];
        if (last?.role === "assistant") {
          copy[copy.length - 1] = { role: "assistant", text: assistant, tools: [...tools] };
        } else {
          copy.push({ role: "assistant", text: assistant, tools: [...tools] });
        }
        return copy;
      });
    };

    try {
      const uploaded = await uploadAttachments();
      setAttachments([]);
      const payload: Record<string, unknown> = {
        input_value: text,
        session_id: sessionId.current,
      };
      const tweaks = buildTweaks();
      if (tweaks) payload.tweaks = tweaks;
      if (uploaded.length) payload.files = uploaded;

      await streamRun(flowId, payload, apiKey, (event) => {
        if (event.kind === "token") {
          assistant += String((event.data as Record<string, unknown>)?.delta ?? "");
          appendAssistant();
        } else if (event.kind === "tool_call") {
          const tc = (event.data as Record<string, unknown>) ?? {};
          tools.push(`→ ${String(tc.name ?? "tool")} ${String(tc.arguments ?? "")}`.trim());
          appendAssistant();
        } else if (event.kind === "tool_result") {
          const tr = (event.data as Record<string, unknown>) ?? {};
          tools.push(`← ${String(tr.name ?? "tool")}: ${String(tr.content ?? "")}`.trim());
          appendAssistant();
        } else if (event.kind === "run_completed") {
          const outputs = (event.data as Record<string, unknown>)?.outputs as Record<string, unknown> | undefined;
          if (outputs) {
            const first = Object.values(outputs)[0];
            if (typeof first === "string" && first && !assistant) {
              assistant = first;
              appendAssistant();
            }
          }
        } else if (event.kind === "run_failed") {
          const err = (event.data as Record<string, unknown>)?.error as Record<string, unknown> | undefined;
          setError(String(err?.message ?? "run failed"));
        }
      });
    } catch (e) {
      setError(e instanceof ApiError ? `${e.type}: ${e.message}` : String(e));
    } finally {
      setBusy(false);
    }
  };

  if (!flowId) {
    return <div style={{ padding: 24 }}>Open a flow first (Projects → open), then use the Playground.</div>;
  }

  const publicLink = `${window.location.origin}/api/v1/run/${flowId}`;

  return (
    <div style={{ display: "flex", flexDirection: "column", height: "100%", fontFamily: "system-ui, sans-serif" }}>
      <div style={{ padding: "10px 16px", borderBottom: "1px solid #e5e7eb", display: "flex", gap: 8, alignItems: "center", flexWrap: "wrap" }}>
        <strong>{flow?.name ?? flowId}</strong>
        <span style={{ color: "#6b7280", fontSize: 13 }}>Playground · session {sessionId.current}</span>
        <button type="button" onClick={() => { setShowMemory((v) => !v); if (!showMemory) void loadMemory().catch((e) => setError(String(e))); }}>
          {showMemory ? "Hide memory" : "Memory"}
        </button>
        <button type="button" onClick={() => setShowTweaks((v) => !v)}>
          {showTweaks ? "Hide tweaks" : "Tweaks"}
        </button>
        <button
          type="button"
          onClick={() => {
            void navigator.clipboard?.writeText(publicLink).catch(() => undefined);
            setError(`Public run endpoint: ${publicLink} (POST {input_value})`);
          }}
        >
          Copy run link
        </button>
        <input
          value={apiKey}
          onChange={(e) => setApiKey(e.target.value)}
          placeholder="API key (if required)"
          type="password"
          style={{ marginLeft: "auto", width: 220, padding: "6px 8px" }}
        />
      </div>

      {showTweaks && (
        <div style={{ padding: 12, borderBottom: "1px solid #e5e7eb", display: "grid", gap: 8 }}>
          {tweakableNodes.map((node) => (
            <label key={node.id} style={{ display: "grid", gap: 4, fontSize: 13 }}>
              <span>{node.data.node.display_name} <code style={{ color: "#6b7280" }}>{node.id}</code></span>
              <textarea
                rows={2}
                placeholder='{"field": value}'
                value={tweakDraft[node.id] ?? ""}
                onChange={(e) => setTweakDraft((d) => ({ ...d, [node.id]: e.target.value }))}
                style={{ fontFamily: "monospace" }}
              />
            </label>
          ))}
          {tweakableNodes.length === 0 && <div style={{ color: "#6b7280" }}>No tweakable nodes in this flow.</div>}
        </div>
      )}

      {showMemory && (
        <div style={{ padding: 12, borderBottom: "1px solid #e5e7eb", display: "grid", gap: 8 }}>
          {memory.map((m, i) => (
            <div key={i} style={{ display: "flex", gap: 6 }}>
              <select
                value={m.role}
                onChange={(e) => setMemory((prev) => prev.map((x, j) => (j === i ? { ...x, role: e.target.value } : x)))}
              >
                <option value="system">system</option>
                <option value="user">user</option>
                <option value="assistant">assistant</option>
              </select>
              <input
                value={m.content}
                onChange={(e) => setMemory((prev) => prev.map((x, j) => (j === i ? { ...x, content: e.target.value } : x)))}
                style={{ flex: 1 }}
              />
              <button type="button" onClick={() => setMemory((prev) => prev.filter((_, j) => j !== i))}>×</button>
            </div>
          ))}
          <div style={{ display: "flex", gap: 8 }}>
            <button type="button" onClick={() => setMemory((prev) => [...prev, { role: "user", content: "" }])}>+ Message</button>
            <button type="button" onClick={() => void saveMemory().catch((e) => setError(String(e)))}>Save memory</button>
            <button type="button" onClick={() => void clearMemory().catch((e) => setError(String(e)))}>Clear memory</button>
          </div>
        </div>
      )}

      <div style={{ flex: 1, overflowY: "auto", padding: 16, display: "flex", flexDirection: "column", gap: 10 }}>
        {messages.length === 0 && <div style={{ color: "#6b7280" }}>Send a message to run the flow.</div>}
        {messages.map((m, i) => (
          <div key={i} style={{ alignSelf: m.role === "user" ? "flex-end" : "flex-start", maxWidth: "85%" }}>
            <div
              style={{
                background: m.role === "user" ? "#6366f1" : "#f3f4f6",
                color: m.role === "user" ? "#fff" : "#111827",
                borderRadius: 12,
                padding: "8px 12px",
                whiteSpace: "pre-wrap",
              }}
            >
              {m.text.startsWith("{") || m.text.startsWith("[") ? <ArtifactView value={safeParse(m.text) ?? m.text} /> : m.text}
            </div>
            {m.tools && m.tools.length > 0 && (
              <div style={{ fontSize: 12, color: "#6b7280", marginTop: 4 }}>
                {m.tools.map((t, j) => (
                  <div key={j}>{t}</div>
                ))}
              </div>
            )}
          </div>
        ))}
        {error && <div style={{ color: "#b91c1c" }}>{error}</div>}
      </div>

      {attachments.length > 0 && (
        <div style={{ padding: "0 12px", fontSize: 13, color: "#374151" }}>
          Attachments: {attachments.map((f) => f.name).join(", ")}
        </div>
      )}

      <form
        onSubmit={(e) => {
          e.preventDefault();
          void send();
        }}
        style={{ display: "flex", gap: 8, padding: 12, borderTop: "1px solid #e5e7eb" }}
      >
        <button type="button" onClick={() => fileInputRef.current?.click()}>📎</button>
        <input
          ref={fileInputRef}
          type="file"
          multiple
          hidden
          onChange={(e) => setAttachments(Array.from(e.target.files ?? []))}
        />
        <input
          value={input}
          onChange={(e) => setInput(e.target.value)}
          placeholder={busy ? "Running…" : "Message the flow…"}
          disabled={busy}
          style={{ flex: 1, padding: "10px 12px", border: "1px solid #d1d5db", borderRadius: 10 }}
        />
        <button type="submit" disabled={busy || (!input.trim() && attachments.length === 0)} style={{ padding: "10px 16px" }}>
          Send
        </button>
      </form>
    </div>
  );
}

function safeParse(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}
