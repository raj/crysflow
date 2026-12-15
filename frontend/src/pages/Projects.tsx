import React, { useEffect, useState } from "react";
import { api, type FlowSummary, type Folder } from "../api/client";
import { useEditorStore } from "../store/editorStore";

export default function Projects() {
  const openFlow = useEditorStore((s) => s.openFlow);
  const setPage = useEditorStore((s) => s.setPage);
  const [flows, setFlows] = useState<FlowSummary[]>([]);
  const [folders, setFolders] = useState<Folder[]>([]);
  const [search, setSearch] = useState("");
  const [newName, setNewName] = useState("");
  const [error, setError] = useState<string | null>(null);

  const load = async () => {
    try {
      const [f, fo] = await Promise.all([api.listFlows(search || undefined), api.listFolders()]);
      setFlows(f.flows);
      setFolders(fo.folders);
      setError(null);
    } catch (e) {
      setError(String(e));
    }
  };

  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [search]);

  const open = async (id: string) => {
    try {
      const doc = await api.getFlow(id);
      const summaryVersion = flows.find((f) => f.id === id)?.version;
      openFlow(id, doc as never, Number((doc as Record<string, unknown>)["version"] ?? summaryVersion ?? 1));
    } catch (e) {
      setError(String(e));
    }
  };

  const create = async () => {
    if (!newName.trim()) return;
    try {
      await api.createFlow({
        name: newName.trim(),
        description: "",
        crysflow_version: "1.0",
        data: { nodes: [], edges: [], viewport: { x: 0, y: 0, zoom: 1 } },
      });
      setNewName("");
      await load();
    } catch (e) {
      setError(String(e));
    }
  };

  return (
    <div style={{ padding: 24, fontFamily: "system-ui, sans-serif", maxWidth: 900, margin: "0 auto" }}>
      <h1 style={{ fontSize: 22, marginBottom: 4 }}>Projects</h1>
      <p style={{ color: "#6b7280", marginTop: 0 }}>CrysFlow — LangFlow, crystallized.</p>

      {error && <div style={{ color: "#b91c1c", marginBottom: 12 }}>{error}</div>}

      <div style={{ display: "flex", gap: 8, marginBottom: 16 }}>
        <input
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          placeholder="Search flows…"
          style={{ flex: 1, padding: "8px 10px", border: "1px solid #d1d5db", borderRadius: 8 }}
        />
        <input
          value={newName}
          onChange={(e) => setNewName(e.target.value)}
          placeholder="New flow name"
          style={{ padding: "8px 10px", border: "1px solid #d1d5db", borderRadius: 8 }}
        />
        <button onClick={() => void create()}>Create flow</button>
      </div>

      {folders.length > 0 && (
        <div style={{ marginBottom: 12, color: "#374151", fontSize: 13 }}>
          Folders: {folders.map((f) => f.name).join(" · ")}
        </div>
      )}

      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fill, minmax(240px, 1fr))", gap: 12 }}>
        {flows.map((f) => (
          <div key={f.id} style={{ border: "1px solid #e5e7eb", borderRadius: 12, padding: 14, background: "#fff" }}>
            <div style={{ fontWeight: 600 }}>{f.name}</div>
            <div style={{ color: "#6b7280", fontSize: 13, minHeight: 36 }}>{f.description}</div>
            <div style={{ color: "#9ca3af", fontSize: 12, marginBottom: 10 }}>
              {f.nodes} nodes · {f.edges} edges · v{f.version}
            </div>
            <div style={{ display: "flex", gap: 6 }}>
              <button onClick={() => void open(f.id)}>Open</button>
              <button
                onClick={async () => {
                  await api.deleteFlow(f.id);
                  await load();
                }}
              >
                Delete
              </button>
              <button onClick={() => { setPage("playground"); void open(f.id); }}>Playground</button>
            </div>
          </div>
        ))}
      </div>
      {flows.length === 0 && <div style={{ color: "#6b7280" }}>No flows yet — create your first one above.</div>}
    </div>
  );
}
