import React, { useMemo, useState } from "react";
import type { ComponentDefinition } from "../api/client";
import { categoryIcon, componentIcon } from "./icons";

interface SidebarProps {
  definitions: ComponentDefinition[];
}

export default function Sidebar({ definitions }: SidebarProps) {
  const [query, setQuery] = useState("");
  const [showLegacy, setShowLegacy] = useState(false);

  const filtered = useMemo(() => {
    const q = query.toLowerCase();
    return definitions.filter(
      (d) =>
        (showLegacy || !(d as unknown as { legacy?: boolean }).legacy) &&
        (d.name.toLowerCase().includes(q) || d.display_name.toLowerCase().includes(q)),
    );
  }, [definitions, query, showLegacy]);

  const categories = useMemo(() => {
    const map = new Map<string, ComponentDefinition[]>();
    for (const def of filtered) {
      const key = def.bundle ? `${def.bundle} · ${def.category}` : def.category;
      if (!map.has(key)) map.set(key, []);
      map.get(key)!.push(def);
    }
    return [...map.entries()];
  }, [filtered]);

  return (
    <aside style={{ width: 280, borderRight: "1px solid #e5e7eb", overflowY: "auto", padding: 12, fontFamily: "system-ui, sans-serif" }}>
      <input
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        placeholder="Search components…"
        style={{ width: "100%", padding: "8px 10px", border: "1px solid #d1d5db", borderRadius: 8, marginBottom: 8 }}
      />
      <label style={{ display: "flex", gap: 6, alignItems: "center", fontSize: 13, marginBottom: 10 }}>
        <input type="checkbox" checked={showLegacy} onChange={(e) => setShowLegacy(e.target.checked)} />
        Show legacy components
      </label>
      {categories.map(([category, defs]) => (
        <div key={category} style={{ marginBottom: 14 }}>
          <div style={{ fontWeight: 600, fontSize: 13, marginBottom: 6, display: "flex", alignItems: "center", gap: 7 }}>
            <i
              className={categoryIcon(category)}
              aria-hidden
              style={{ width: 16, textAlign: "center", color: "#6366f1", fontSize: 12 }}
            />
            <span>{category}</span>
          </div>
          {defs.map((def) => (
            <div
              key={def.name}
              draggable
              onDragStart={(e) => {
                e.dataTransfer.setData("application/crysflow-component", def.name);
                e.dataTransfer.effectAllowed = "move";
              }}
              title={def.description}
              style={{
                border: "1px solid #e5e7eb",
                borderRadius: 8,
                padding: "8px 10px",
                marginBottom: 6,
                cursor: "grab",
                background: "#fff",
                display: "flex",
                alignItems: "center",
                gap: 9,
              }}
            >
              <i
                className={componentIcon(def.icon, category)}
                aria-hidden
                style={{ width: 18, textAlign: "center", color: "#4b5563", fontSize: 14, flexShrink: 0 }}
              />
              <div style={{ minWidth: 0 }}>
                <div style={{ fontWeight: 500 }}>{def.display_name}</div>
                <div style={{ color: "#6b7280", fontSize: 12 }}>{def.name} · v{def.version}</div>
              </div>
            </div>
          ))}
        </div>
      ))}
      {filtered.length === 0 && <div style={{ color: "#6b7280", fontSize: 13 }}>No components match.</div>}
    </aside>
  );
}
