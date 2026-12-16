import React from "react";
import { useEditorStore } from "../store/editorStore";
import type { FlowTemplateField } from "../api/flowTypes";

export default function Inspector() {
  const flow = useEditorStore((s) => s.flow);
  const selectedNodeId = useEditorStore((s) => s.selectedNodeId);
  const setFlow = useEditorStore((s) => s.setFlow);

  const node = flow?.data.nodes.find((n) => n.id === selectedNodeId);
  if (!flow || !node) {
    return (
      <aside style={{ width: 320, borderLeft: "1px solid #e5e7eb", padding: 12, fontFamily: "system-ui, sans-serif" }}>
        <div style={{ color: "#6b7280", fontSize: 13 }}>Select a component to edit its parameters.</div>
      </aside>
    );
  }

  const updateField = (fieldName: string, patch: Partial<FlowTemplateField>) => {
    const next = {
      ...flow,
      data: {
        ...flow.data,
        nodes: flow.data.nodes.map((n) =>
          n.id !== node.id
            ? n
            : {
                ...n,
                data: {
                  ...n.data,
                  node: {
                    ...n.data.node,
                    template: {
                      ...n.data.node.template,
                      [fieldName]: { ...(n.data.node.template[fieldName] as FlowTemplateField), ...patch },
                    },
                  },
                },
              },
        ),
      },
    };
    setFlow(next);
  };

  const fields = Object.entries(node.data.node.template).filter(
    ([k]) => k !== "_type" && k !== "code",
  ) as Array<[string, FlowTemplateField]>;

  return (
    <aside style={{ width: 340, borderLeft: "1px solid #e5e7eb", overflowY: "auto", padding: 12, fontFamily: "system-ui, sans-serif" }}>
      <div style={{ fontWeight: 600, marginBottom: 2 }}>{node.data.node.display_name}</div>
      <div style={{ color: "#6b7280", fontSize: 12, marginBottom: 12 }}>{node.data.type} · {node.id}</div>

      <label style={{ display: "flex", gap: 6, alignItems: "center", fontSize: 13, marginBottom: 10 }}>
        <input
          type="checkbox"
          checked={Boolean(node.data.node.frozen)}
          onChange={(e) => {
            setFlow({
              ...flow,
              data: {
                ...flow.data,
                nodes: flow.data.nodes.map((n) =>
                  n.id === node.id ? { ...n, data: { ...n.data, node: { ...n.data.node, frozen: e.target.checked } } } : n,
                ),
              },
            });
          }}
        />
        Frozen (reuse cached output)
      </label>

      {fields.map(([name, field]) => (
        <div key={name} style={{ marginBottom: 12 }}>
          <label style={{ display: "block", fontSize: 13, fontWeight: 500, marginBottom: 4 }}>
            {String(field.display_name ?? name)}
            {field.required ? " *" : ""}
          </label>
          {field.info ? <div style={{ color: "#6b7280", fontSize: 12, marginBottom: 4 }}>{String(field.info)}</div> : null}
          {field._input_type === "HandleInput" ? (
            <div style={{ fontSize: 12, color: "#374151" }}>
              Connected port · accepts {(field.input_types ?? []).join(", ")}
            </div>
          ) : field._input_type === "BoolInput" ? (
            <input
              type="checkbox"
              checked={Boolean(field.value)}
              onChange={(e) => updateField(name, { value: e.target.checked })}
            />
          ) : field._input_type === "DropdownInput" ? (
            <select
              value={String(field.value ?? "")}
              onChange={(e) => updateField(name, { value: e.target.value })}
              style={{ width: "100%", padding: 6 }}
            >
              {(field.options ?? []).map((o) => (
                <option key={String(o)} value={String(o)}>{String(o)}</option>
              ))}
            </select>
          ) : field.type === "secret" || field.password ? (
            <div>
              <input
                type="password"
                placeholder={field.global_variable ? `From global variable ${field.global_variable}` : "Secret value"}
                onChange={(e) => updateField(name, { value: e.target.value })}
                style={{ width: "100%", padding: 6 }}
              />
              {field.global_variable ? (
                <div style={{ fontSize: 12, color: "#6b7280" }}>Bound to global variable: {String(field.global_variable)}</div>
              ) : null}
            </div>
          ) : field.multiline || field.type === "prompt" || field.type === "json" ? (
            <textarea
              value={String(field.value ?? "")}
              rows={4}
              onChange={(e) => updateField(name, { value: e.target.value })}
              style={{ width: "100%", padding: 6 }}
            />
          ) : field.type === "int" || field.type === "float" ? (
            <input
              type="text"
              inputMode="decimal"
              value={String(field.value ?? "")}
              onChange={(e) => {
                const raw = e.target.value;
                if (raw === "" || raw === "-") {
                  updateField(name, { value: raw });
                } else {
                  const n = Number(raw);
                  updateField(name, { value: Number.isNaN(n) ? raw : n });
                }
              }}
              style={{ width: "100%", padding: 6 }}
            />
          ) : (
            <input
              value={String(field.value ?? "")}
              onChange={(e) => updateField(name, { value: e.target.value })}
              style={{ width: "100%", padding: 6 }}
            />
          )}
        </div>
      ))}
    </aside>
  );
}
