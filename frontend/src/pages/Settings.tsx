import React, { useEffect, useState } from "react";
import { api } from "../api/client";
import { useEditorStore } from "../store/editorStore";

export default function Settings() {
  const apiKey = useEditorStore((s) => s.apiKey);
  const setApiKey = useEditorStore((s) => s.setApiKey);
  const [keys, setKeys] = useState<Array<{ id: string; name: string; flow_id: string | null }>>([]);
  const [newKeyName, setNewKeyName] = useState("");
  const [createdKey, setCreatedKey] = useState<string | null>(null);
  const [varName, setVarName] = useState("");
  const [varValue, setVarValue] = useState("");
  const [variables, setVariables] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);

  const load = async () => {
    try {
      const [k, v] = await Promise.all([api.listApiKeys(), api.listVariables()]);
      setKeys(k.api_keys);
      setVariables(v.variables);
    } catch (e) {
      setError(String(e));
    }
  };

  useEffect(() => {
    void load();
  }, []);

  return (
    <div style={{ padding: 24, fontFamily: "system-ui, sans-serif", maxWidth: 800, margin: "0 auto", display: "grid", gap: 24 }}>
      <h1 style={{ fontSize: 22, margin: 0 }}>Settings</h1>
      {error && <div style={{ color: "#b91c1c" }}>{error}</div>}

      <section>
        <h2 style={{ fontSize: 16 }}>Your API key (for runs)</h2>
        <input
          type="password"
          value={apiKey}
          onChange={(e) => setApiKey(e.target.value)}
          placeholder="cfk_…"
          style={{ width: 360, padding: "8px 10px" }}
        />
      </section>

      <section>
        <h2 style={{ fontSize: 16 }}>API keys</h2>
        <div style={{ display: "flex", gap: 8, marginBottom: 10 }}>
          <input
            value={newKeyName}
            onChange={(e) => setNewKeyName(e.target.value)}
            placeholder="Key name"
            style={{ padding: "8px 10px" }}
          />
          <button
            onClick={async () => {
              const created = await api.createApiKey(newKeyName || "unnamed");
              setCreatedKey(created.key);
              await load();
            }}
          >
            Create key
          </button>
        </div>
        {createdKey && (
          <div style={{ background: "#fef3c7", padding: 10, borderRadius: 8, marginBottom: 10 }}>
            New key (shown once): <code>{createdKey}</code>
          </div>
        )}
        {keys.map((k) => (
          <div key={k.id} style={{ display: "flex", gap: 8, alignItems: "center", marginBottom: 6 }}>
            <span>{k.name}</span>
            <span style={{ color: "#6b7280", fontSize: 12 }}>{k.flow_id ?? "(all flows)"}</span>
            <button
              onClick={async () => {
                await api.revokeApiKey(k.id);
                await load();
              }}
            >
              Revoke
            </button>
          </div>
        ))}
      </section>

      <section>
        <h2 style={{ fontSize: 16 }}>Global variables</h2>
        <div style={{ display: "flex", gap: 8, marginBottom: 10 }}>
          <input value={varName} onChange={(e) => setVarName(e.target.value)} placeholder="NAME" style={{ padding: "8px 10px" }} />
          <input value={varValue} onChange={(e) => setVarValue(e.target.value)} placeholder="value (stored encrypted)" type="password" style={{ padding: "8px 10px", flex: 1 }} />
          <button
            onClick={async () => {
              await api.setVariable(varName, varValue, true);
              setVarValue("");
              await load();
            }}
          >
            Save
          </button>
        </div>
        {Object.keys(variables).map((name) => (
          <div key={name} style={{ display: "flex", gap: 8, alignItems: "center", marginBottom: 6 }}>
            <code>{name}</code>
            <span style={{ color: "#6b7280" }}>••••••</span>
            <button
              onClick={async () => {
                await api.deleteVariable(name);
                await load();
              }}
            >
              Delete
            </button>
          </div>
        ))}
      </section>

      <section>
        <h2 style={{ fontSize: 16 }}>Keyboard shortcuts</h2>
        <ul style={{ color: "#374151", fontSize: 14 }}>
          <li><code>?</code> — this shortcuts list</li>
          <li>Drag components from the sidebar onto the canvas</li>
          <li>Click a node to edit it in the inspector</li>
          <li>Zoom with scroll, pan with drag on empty canvas</li>
        </ul>
      </section>
    </div>
  );
}
