import React, { useRef, useState } from "react";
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
  // Flush any trailing partial line (server closed without final newline).
  buffer += decoder.decode();
  if (buffer.trim()) dispatch(buffer);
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
  const sessionId = useRef(`session-${Math.random().toString(36).slice(2, 10)}`);

  // Reset conversation state when the opened flow changes (the component
  // stays mounted across flow switches).
  const lastFlowId = useRef<string | null>(null);
  if (flowId !== lastFlowId.current) {
    lastFlowId.current = flowId;
    sessionId.current = `session-${Math.random().toString(36).slice(2, 10)}`;
    if (messages.length > 0) setMessages([]);
    if (error) setError(null);
  }

  const send = async () => {
    if (!flowId || !input.trim() || busy) return;
    const text = input;
    setInput("");
    setError(null);
    setMessages((m) => [...m, { role: "user", text }]);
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
      await streamRun(flowId, { input_value: text, session_id: sessionId.current }, apiKey, (event) => {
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

  return (
    <div style={{ display: "flex", flexDirection: "column", height: "100%", fontFamily: "system-ui, sans-serif" }}>
      <div style={{ padding: "10px 16px", borderBottom: "1px solid #e5e7eb", display: "flex", gap: 8, alignItems: "center" }}>
        <strong>{flow?.name ?? flowId}</strong>
        <span style={{ color: "#6b7280", fontSize: 13 }}>Playground · session {sessionId.current}</span>
        <input
          value={apiKey}
          onChange={(e) => setApiKey(e.target.value)}
          placeholder="API key (if required)"
          type="password"
          style={{ marginLeft: "auto", width: 220, padding: "6px 8px" }}
        />
      </div>

      <div style={{ flex: 1, overflowY: "auto", padding: 16, display: "flex", flexDirection: "column", gap: 10 }}>
        {messages.length === 0 && <div style={{ color: "#6b7280" }}>Send a message to run the flow.</div>}
        {messages.map((m, i) => (
          <div key={i} style={{ alignSelf: m.role === "user" ? "flex-end" : "flex-start", maxWidth: "75%" }}>
            <div
              style={{
                background: m.role === "user" ? "#6366f1" : "#f3f4f6",
                color: m.role === "user" ? "#fff" : "#111827",
                borderRadius: 12,
                padding: "8px 12px",
                whiteSpace: "pre-wrap",
              }}
            >
              {m.text}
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

      <form
        onSubmit={(e) => {
          e.preventDefault();
          void send();
        }}
        style={{ display: "flex", gap: 8, padding: 12, borderTop: "1px solid #e5e7eb" }}
      >
        <input
          value={input}
          onChange={(e) => setInput(e.target.value)}
          placeholder={busy ? "Running…" : "Message the flow…"}
          disabled={busy}
          style={{ flex: 1, padding: "10px 12px", border: "1px solid #d1d5db", borderRadius: 10 }}
        />
        <button type="submit" disabled={busy || !input.trim()} style={{ padding: "10px 16px" }}>
          Send
        </button>
      </form>
    </div>
  );
}
