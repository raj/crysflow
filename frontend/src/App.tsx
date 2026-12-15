import React, { useEffect, useState } from "react";
import { ReactFlowProvider } from "@xyflow/react";
import { useEditorStore } from "./store/editorStore";
import { api, type ComponentDefinition } from "./api/client";
import Sidebar from "./sidebar/Sidebar";
import Canvas from "./canvas/Canvas";
import Inspector from "./inspector/Inspector";
import Playground from "./playground/Playground";
import Projects from "./pages/Projects";
import Monitor from "./pages/Monitor";
import Settings from "./pages/Settings";

const navStyle: React.CSSProperties = {
  display: "flex",
  gap: 8,
  alignItems: "center",
  padding: "10px 16px",
  borderBottom: "1px solid #e5e7eb",
  fontFamily: "system-ui, sans-serif",
};

type Page = "projects" | "editor" | "playground" | "monitor" | "settings";

function NavButton({ label, page }: { label: string; page: Page }) {
  const current = useEditorStore((s) => s.page);
  const setPage = useEditorStore((s) => s.setPage);
  return (
    <button
      onClick={() => setPage(page)}
      style={{
        padding: "6px 12px",
        borderRadius: 8,
        border: current === page ? "1px solid #6366f1" : "1px solid #d1d5db",
        background: current === page ? "#eef2ff" : "#fff",
        cursor: "pointer",
      }}
    >
      {label}
    </button>
  );
}

export default function App() {
  const page = useEditorStore((s) => s.page);
  const flow = useEditorStore((s) => s.flow);
  const setFlow = useEditorStore((s) => s.setFlow);
  const dirty = useEditorStore((s) => s.dirty);
  const markSaved = useEditorStore((s) => s.markSaved);
  const flowId = useEditorStore((s) => s.flowId);
  const [definitions, setDefinitions] = useState<ComponentDefinition[]>([]);
  const [saveError, setSaveError] = useState<string | null>(null);

  useEffect(() => {
    api
      .listComponents()
      .then((r) => setDefinitions(r.components))
      .catch((e) => console.error("components load failed", e));
    api.health().catch(() => undefined);
  }, []);

  // Debounced, single-flight autosave: edits made during a save re-queue
  // one more save instead of being clobbered by markSaved. The server is
  // the source of truth for the version counter.
  const savingRef = React.useRef(false);
  useEffect(() => {
    if (!dirty || !flow) return;
    const timer = setTimeout(async () => {
      if (savingRef.current) return;
      savingRef.current = true;
      try {
        let savedVersion = useEditorStore.getState().version;
        if (flowId) {
          const updated = await api.updateFlow(flowId, { ...flow, version_token: savedVersion }) as Record<string, unknown>;
          savedVersion = Number(updated["version"] ?? savedVersion + 1);
        } else {
          const created = await api.createFlow(flow);
          const newId = (created.flow as Record<string, unknown>)["id"] as string;
          useEditorStore.setState({ flowId: newId });
          savedVersion = 1;
        }
        setSaveError(null);
        const stillDirty = useEditorStore.getState().dirty;
        markSaved(savedVersion);
        if (stillDirty) {
          // Edits landed during the flight: stay dirty so the effect re-runs.
          useEditorStore.setState({ dirty: true });
        }
      } catch (e) {
        setSaveError(String(e));
      } finally {
        savingRef.current = false;
      }
    }, 800);
    return () => clearTimeout(timer);
  }, [flow, dirty, flowId, markSaved]);

  return (
    <div style={{ height: "100vh", display: "flex", flexDirection: "column" }}>
      <header style={navStyle}>
        <strong style={{ marginRight: 12 }}>CrysFlow</strong>
        <NavButton label="Projects" page="projects" />
        <NavButton label="Editor" page="editor" />
        <NavButton label="Playground" page="playground" />
        <NavButton label="Monitor" page="monitor" />
        <NavButton label="Settings" page="settings" />
        <span style={{ marginLeft: "auto", color: saveError ? "#b91c1c" : "#6b7280", fontSize: 13 }}>
          {saveError ? `Save failed: ${saveError}` : dirty ? "Saving…" : flow ? "Saved" : ""}
        </span>
      </header>

      <div style={{ flex: 1, minHeight: 0, display: "flex" }}>
        {page === "projects" && (
          <div style={{ flex: 1, overflowY: "auto" }}>
            <Projects />
          </div>
        )}
        {page === "editor" && (
          <>
            <Sidebar definitions={definitions} />
            <div style={{ flex: 1, minWidth: 0 }}>
              <ReactFlowProvider>
                <Canvas definitions={definitions} />
              </ReactFlowProvider>
            </div>
            <Inspector />
          </>
        )}
        {page === "playground" && (
          <div style={{ flex: 1, minWidth: 0 }}>
            <Playground />
          </div>
        )}
        {page === "monitor" && (
          <div style={{ flex: 1, overflowY: "auto" }}>
            <Monitor />
          </div>
        )}
        {page === "settings" && (
          <div style={{ flex: 1, overflowY: "auto" }}>
            <Settings />
          </div>
        )}
      </div>
    </div>
  );
}
