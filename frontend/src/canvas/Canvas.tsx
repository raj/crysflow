import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  ReactFlow,
  ReactFlowProvider,
  Background,
  Controls,
  MiniMap,
  applyEdgeChanges,
  applyNodeChanges,
  type Node,
  type Edge,
  type Connection,
  type NodeChange,
  type EdgeChange,
  Handle,
  Position,
} from "@xyflow/react";
import "@xyflow/react/dist/style.css";
import { useEditorStore } from "../store/editorStore";
import type { ComponentDefinition } from "../api/client";
import { api } from "../api/client";
import type { FlowDocument, FlowNode, FlowEdge, FlowTemplateField } from "../api/flowTypes";
import { decodeHandle, edgeId, portColor, shortId } from "../api/flowTypes";

interface CanvasProps {
  definitions: ComponentDefinition[];
}

function definitionToNode(def: ComponentDefinition, x: number, y: number): FlowNode {
  const id = `${def.name}-${shortId()}`;
  const template: Record<string, FlowTemplateField | string> = { _type: "Component" };
  for (const param of def.params) {
    template[param.name] = {
      _input_type: param._input_type,
      name: param.name,
      display_name: param.display_name,
      info: param.info ?? "",
      type: param.type,
      value: param.default_value !== undefined ? param.default_value : "",
      required: param.required,
      show: param.show,
      advanced: param.advanced,
      list: param.list,
      multiline: param.multiline,
      password: param.password,
      tool_mode: param.tool_mode,
      options: param.options,
      input_types: param.input_types ?? undefined,
      global_variable: param.global_variable ?? undefined,
    };
  }
  return {
    id,
    type: "genericNode",
    position: { x, y },
    measured: { width: 320, height: 180 },
    data: {
      id,
      type: def.name,
      showNode: true,
      node: {
        name: def.name,
        display_name: def.display_name,
        description: def.description,
        icon: def.icon,
        base_classes: def.base_classes,
        field_order: def.params.map((p) => p.name),
        template,
        outputs: def.outputs as unknown as FlowNode["data"]["node"]["outputs"],
        metadata: { module: "", code_hash: "", runtime: def.runtime },
      },
    },
  };
}

function compatible(sourceTypes: string[], accepted: string[] | undefined): boolean {
  if (!accepted || accepted.length === 0) return true;
  if (sourceTypes.includes("other") || accepted.includes("other")) return true;
  return sourceTypes.some((t) => accepted.includes(t));
}

interface MenuState {
  nodeId: string;
  x: number;
  y: number;
}

function useHistory() {
  const undoStack = useRef<string[]>([]);
  const redoStack = useRef<string[]>([]);

  const push = useCallback((doc: FlowDocument) => {
    undoStack.current.push(JSON.stringify(doc));
    if (undoStack.current.length > 100) undoStack.current.shift();
    redoStack.current = [];
  }, []);

  const undo = useCallback((current: FlowDocument): FlowDocument | null => {
    const prev = undoStack.current.pop();
    if (!prev) return null;
    redoStack.current.push(JSON.stringify(current));
    return JSON.parse(prev) as FlowDocument;
  }, []);

  const redo = useCallback((current: FlowDocument): FlowDocument | null => {
    const next = redoStack.current.pop();
    if (!next) return null;
    undoStack.current.push(JSON.stringify(current));
    return JSON.parse(next) as FlowDocument;
  }, []);

  return { push, undo, redo };
}

function ComponentNodeCard({
  id,
  data,
  selected,
  onMenu,
}: {
  id: string;
  data: FlowNode["data"];
  selected?: boolean;
  onMenu: (nodeId: string, x: number, y: number) => void;
}) {
  const outputs = data.node.outputs ?? [];
  const fields = Object.values(data.node.template).filter(
    (v): v is Exclude<typeof v, string> => typeof v === "object" && v !== null,
  ) as Array<Record<string, unknown>>;
  const handles = fields.filter((f) => f._input_type === "HandleInput");

  return (
    <div
      style={{
        width: 300,
        background: "#fff",
        border: selected ? "2px solid #6366f1" : "1px solid #d1d5db",
        borderRadius: 10,
        padding: "10px 12px",
        fontFamily: "system-ui, sans-serif",
        fontSize: 13,
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
        <div style={{ fontWeight: 600, flex: 1 }}>{data.node.display_name}</div>
        {data.node.frozen ? <span title="Frozen">❄</span> : null}
        {data.node.tool_mode ? <span title="Tool mode">🔧</span> : null}
        <button
          type="button"
          aria-label="Node menu"
          onClick={(e) => {
            e.stopPropagation();
            onMenu(id, e.clientX, e.clientY);
          }}
          style={{ border: "1px solid #d1d5db", borderRadius: 6, background: "#fff", cursor: "pointer", padding: "2px 7px" }}
        >
          ⋯
        </button>
      </div>
      <div style={{ color: "#6b7280", fontSize: 12, marginBottom: 8 }}>{data.node.description}</div>
      {handles.map((f) => (
        <div key={String(f.name)} style={{ display: "flex", alignItems: "center", gap: 6, margin: "2px 0" }}>
          <Handle
            type="target"
            position={Position.Left}
            id={String(f.name)}
            style={{ background: portColor(String((f.input_types as string[] | undefined)?.[0] ?? "other")) }}
          />
          <span>{String(f.display_name ?? f.name)}</span>
        </div>
      ))}
      {outputs.map((o) => (
        <div key={o.name} style={{ display: "flex", alignItems: "center", justifyContent: "flex-end", gap: 6, margin: "2px 0" }}>
          <span>{o.display_name ?? o.name}</span>
          <Handle
            type="source"
            position={Position.Right}
            id={o.name}
            style={{ background: portColor(o.types?.[0] ?? "other") }}
          />
        </div>
      ))}
    </div>
  );
}

function NoteNodeCard({ data, selected }: { data: FlowNode["data"]; selected?: boolean }) {
  return (
    <div
      style={{
        width: 260,
        background: "#fef9c3",
        border: selected ? "2px solid #eab308" : "1px solid #fde68a",
        borderRadius: 8,
        padding: 10,
        fontFamily: "system-ui, sans-serif",
        fontSize: 13,
        whiteSpace: "pre-wrap",
      }}
    >
      {String(data.node.description ?? "")}
    </div>
  );
}

export default function Canvas({ definitions }: CanvasProps) {
  const flow = useEditorStore((s) => s.flow);
  const flowId = useEditorStore((s) => s.flowId);
  const setFlow = useEditorStore((s) => s.setFlow);
  const setSelectedNode = useEditorStore((s) => s.setSelectedNode);
  const apiKey = useEditorStore((s) => s.apiKey);
  const reactFlow = useRef<import("@xyflow/react").ReactFlowInstance | null>(null);
  const history = useHistory();
  const [menu, setMenu] = useState<MenuState | null>(null);
  const [inspectText, setInspectText] = useState<string | null>(null);
  const [showShortcuts, setShowShortcuts] = useState(false);
  const [zoomLevel, setZoomLevel] = useState(1);

  const locked = Boolean(flow?.locked);

  const commit = useCallback(
    (next: FlowDocument) => {
      if (flow) history.push(flow);
      setFlow(next);
    },
    [flow, history, setFlow],
  );

  const nodes = useMemo<Node[]>(() => ((flow?.data.nodes ?? []) as unknown) as Node[], [flow]);
  // React Flow matches an edge's sourceHandle/targetHandle against the plain
  // port ids rendered inside the nodes (output name / field name). The stored
  // document keeps the Langflow-style œ-encoded handle JSON, so resolve the
  // plain ids here — prefer the structured `data` handles, fall back to
  // decoding the encoded strings (imported flows, older documents).
  const edges = useMemo<Edge[]>(
    () =>
      (flow?.data.edges ?? []).map((edge) => {
        const sourceHandle =
          edge.data?.sourceHandle?.name ?? String(decodeHandle(edge.sourceHandle)?.name ?? "");
        const targetHandle =
          edge.data?.targetHandle?.fieldName ?? String(decodeHandle(edge.targetHandle)?.fieldName ?? "");
        return { ...edge, sourceHandle, targetHandle } as unknown as Edge;
      }),
    [flow],
  );

  // Apply changes against the store's CURRENT document (getState), not the
  // render snapshot: two change batches in one tick would otherwise drop
  // the earlier mutation (review C8).
  const onNodesChange = useCallback(
    (changes: NodeChange[]) => {
      const current = useEditorStore.getState().flow;
      if (!current || useEditorStore.getState().flow?.locked) return;
      const currentNodes = ((current.data.nodes ?? []) as unknown) as Node[];
      const next = applyNodeChanges(changes, currentNodes) as unknown as FlowNode[];
      setFlow({ ...current, data: { ...current.data, nodes: next } });
    },
    [setFlow],
  );

  const onEdgesChange = useCallback(
    (changes: EdgeChange[]) => {
      const current = useEditorStore.getState().flow;
      if (!current || current.locked) return;
      const currentEdges = ((current.data.edges ?? []) as unknown) as Edge[];
      const next = applyEdgeChanges(changes, currentEdges) as unknown as FlowEdge[];
      setFlow({ ...current, data: { ...current.data, edges: next } });
    },
    [setFlow],
  );

  const onConnect = useCallback(
    (connection: Connection) => {
      if (locked || !flow || !connection.source || !connection.target || !connection.sourceHandle || !connection.targetHandle) return;
      const sourceNode = flow.data.nodes.find((n) => n.id === connection.source);
      const targetNode = flow.data.nodes.find((n) => n.id === connection.target);
      const output = sourceNode?.data.node.outputs?.find((o) => o.name === connection.sourceHandle);
      const field = targetNode?.data.node.template?.[connection.targetHandle] as Record<string, unknown> | undefined;
      const accepted = field?.input_types as string[] | undefined;
      if (!compatible(output?.types ?? [], accepted)) {
        window.alert(`Incompatible port types: ${output?.types?.join(", ")} → ${accepted?.join(", ")}`);
        return;
      }
      const sourceHandle = {
        dataType: sourceNode?.data.type ?? "",
        id: connection.source,
        name: connection.sourceHandle,
        output_types: output?.types ?? [],
      };
      const targetHandle = {
        fieldName: connection.targetHandle,
        id: connection.target,
        inputTypes: accepted ?? [],
        type: String(field?.type ?? "other"),
      };
      const edge: FlowEdge = {
        id: edgeId(connection.source, sourceHandle, connection.target, targetHandle),
        source: connection.source,
        target: connection.target,
        sourceHandle: JSON.stringify(sourceHandle).replaceAll('"', "œ"),
        targetHandle: JSON.stringify(targetHandle).replaceAll('"', "œ"),
        animated: false,
        className: "",
        selected: false,
        data: { sourceHandle, targetHandle },
      };
      commit({ ...flow, data: { ...flow.data, edges: [...flow.data.edges, edge] } });
    },
    [flow, setFlow, locked, commit],
  );

  const onDrop = useCallback(
    (event: React.DragEvent) => {
      event.preventDefault();
      if (!flow || locked) return;
      const type = event.dataTransfer.getData("application/crysflow-component");
      const def = definitions.find((d) => d.name === type);
      if (!def) return;
      const position = reactFlow.current?.screenToFlowPosition({
        x: event.clientX,
        y: event.clientY,
      }) ?? { x: 100, y: 100 };
      const node = definitionToNode(def, position.x, position.y);
      commit({ ...flow, data: { ...flow.data, nodes: [...flow.data.nodes, node] } });
    },
    [flow, definitions, locked, commit],
  );

  const alignSelected = useCallback(
    (mode: "left" | "top" | "distribute") => {
      if (!flow || locked) return;
      const selected = flow.data.nodes.filter((n) => (n as unknown as { selected?: boolean }).selected);
      if (selected.length < 2) return;
      const minX = Math.min(...selected.map((n) => n.position.x));
      const minY = Math.min(...selected.map((n) => n.position.y));
      const sortedX = [...selected].sort((a, b) => a.position.x - b.position.x);
      const sortedY = [...selected].sort((a, b) => a.position.y - b.position.y);
      const nextNodes = flow.data.nodes.map((n) => {
        if (!selected.includes(n)) return n;
        if (mode === "left") return { ...n, position: { ...n.position, x: minX } };
        if (mode === "top") return { ...n, position: { ...n.position, y: minY } };
        const xi = sortedX.indexOf(n);
        const yi = sortedY.indexOf(n);
        const spreadX = selected.length > 1 ? (Math.max(...selected.map((s) => s.position.x)) - minX) / (selected.length - 1) : 0;
        const spreadY = selected.length > 1 ? (Math.max(...selected.map((s) => s.position.y)) - minY) / (selected.length - 1) : 0;
        return { ...n, position: { x: minX + xi * spreadX, y: minY + yi * spreadY } };
      });
      commit({ ...flow, data: { ...flow.data, nodes: nextNodes } });
    },
    [flow, locked, commit],
  );

  const addNote = useCallback(() => {
    if (!flow || locked) return;
    const center = reactFlow.current?.getViewport()
      ? (() => {
          const vp = reactFlow.current!.getViewport();
          return { x: (window.innerWidth / 2 - vp.x) / vp.zoom, y: (window.innerHeight / 2 - vp.y) / vp.zoom };
        })()
      : { x: 200, y: 200 };
    const id = `Note-${shortId()}`;
    const note: FlowNode = {
      id,
      type: "noteNode",
      position: center,
      measured: { width: 260, height: 90 },
      data: {
        id,
        type: "Note",
        node: {
          name: "Note",
          display_name: "Note",
          description: "Double-click to edit…",
          template: { _type: "Component" },
          outputs: [],
        },
      } as FlowNode["data"],
    };
    commit({ ...flow, data: { ...flow.data, nodes: [...flow.data.nodes, note] } });
  }, [flow, locked, commit]);

  const editNote = useCallback(
    (nodeId: string) => {
      if (!flow || locked) return;
      const node = flow.data.nodes.find((n) => n.id === nodeId);
      if (!node) return;
      const next = window.prompt("Note content (Markdown):", String(node.data.node.description ?? ""));
      if (next === null) return;
      commit({
        ...flow,
        data: {
          ...flow.data,
          nodes: flow.data.nodes.map((n) =>
            n.id === nodeId
              ? { ...n, data: { ...n.data, node: { ...n.data.node, description: next } } }
              : n,
          ),
        },
      });
    },
    [flow, locked, commit],
  );

  // Keyboard: undo/redo, shortcuts dialog, delete selection.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (!flow) return;
      const mod = e.metaKey || e.ctrlKey;
      if (mod && e.key.toLowerCase() === "z" && !e.shiftKey) {
        e.preventDefault();
        const prev = history.undo(flow);
        if (prev) setFlow(prev);
      } else if (mod && (e.key.toLowerCase() === "y" || (e.key.toLowerCase() === "z" && e.shiftKey))) {
        e.preventDefault();
        const next = history.redo(flow);
        if (next) setFlow(next);
      } else if (e.key === "?" && !(e.target instanceof HTMLInputElement) && !(e.target instanceof HTMLTextAreaElement)) {
        setShowShortcuts((v) => !v);
      } else if ((e.key === "Delete" || e.key === "Backspace") && !locked) {
        const target = e.target as HTMLElement;
        if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement) return;
        const selected = flow.data.nodes.filter((n) => (n as unknown as { selected?: boolean }).selected);
        if (selected.length === 0) return;
        e.preventDefault();
        const ids = new Set(selected.map((n) => n.id));
        commit({
          ...flow,
          data: {
            ...flow.data,
            nodes: flow.data.nodes.filter((n) => !ids.has(n.id)),
            edges: flow.data.edges.filter((ed) => !ids.has(ed.source) && !ids.has(ed.target)),
          },
        });
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [flow, locked, history, setFlow, commit]);

  // Presence subscription (concurrent editing).
  useEffect(() => {
    if (!flowId) return;
    const proto = window.location.protocol === "https:" ? "wss:" : "ws:";
    const user = "editor";
    const socket = new WebSocket(`${proto}//${window.location.host}/api/v1/flows/${flowId}/presence?user=${user}`);
    socket.onmessage = () => {
      // Presence heartbeats/payloads: selection cursors are rendered by
      // React Flow remote nodes in a later iteration; for now we keep the
      // channel warm and surface membership through the hub.
    };
    socket.onerror = () => undefined;
    return () => socket.close();
  }, [flowId]);

  const runNode = async (nodeId: string) => {
    if (!flowId) return;
    try {
      const response = await fetch(`/api/v1/run/${flowId}/vertex/${nodeId}`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          ...(apiKey ? { "x-api-key": apiKey } : {}),
        },
        body: JSON.stringify({}),
      });
      const body = await response.json();
      setInspectText(JSON.stringify(body, null, 2));
    } catch (e) {
      setInspectText(`Run failed: ${String(e)}`);
    }
  };

  const nodeActions = (nodeId: string) => {
    if (!flow) return;
    if (flow.locked) {
      // Locked flows expose only non-mutating actions.
      return [
        { label: "Inspect output", run: () => void runNode(nodeId) },
      ];
    }
    const node = flow.data.nodes.find((n) => n.id === nodeId);
    if (!node) return;
    const patchNode = (patch: Partial<FlowNode["data"]["node"]>) =>
      commit({
        ...flow,
        data: {
          ...flow.data,
          nodes: flow.data.nodes.map((n) =>
            n.id === nodeId ? { ...n, data: { ...n.data, node: { ...n.data.node, ...patch } } } : n,
          ),
        },
      });

    return [
      { label: "Run component", run: () => void runNode(nodeId) },
      { label: "Inspect output", run: () => void runNode(nodeId) },
      { label: node.data.node.frozen ? "Unfreeze" : "Freeze", run: () => patchNode({ frozen: !node.data.node.frozen }) },
      { label: node.data.node.tool_mode ? "Disable tool mode" : "Enable tool mode", run: () => patchNode({ tool_mode: !node.data.node.tool_mode }) },
      {
        label: "Duplicate",
        run: () => {
          const copy = structuredClone(node) as FlowNode;
          copy.id = `${copy.data.type}-${shortId()}`;
          copy.data.id = copy.id;
          copy.position = { x: copy.position.x + 40, y: copy.position.y + 40 };
          commit({ ...flow, data: { ...flow.data, nodes: [...flow.data.nodes, copy] } });
        },
      },
      {
        label: "Rename",
        run: () => {
          const next = window.prompt("Display name:", node.data.node.display_name);
          if (next) patchNode({ display_name: next });
        },
      },
      {
        label: "Edit description (Markdown)",
        run: () => {
          const next = window.prompt("Description (Markdown):", String(node.data.node.description ?? ""));
          if (next !== null) patchNode({ description: next });
        },
      },
      ...(node.type === "noteNode" ? [{ label: "Edit note", run: () => editNote(nodeId) }] : []),
      {
        label: "Delete",
        run: () =>
          commit({
            ...flow,
            data: {
              ...flow.data,
              nodes: flow.data.nodes.filter((n) => n.id !== nodeId),
              edges: flow.data.edges.filter((e) => e.source !== nodeId && e.target !== nodeId),
            },
          }),
      },
    ];
  };

  if (!flow) {
    return <div style={{ padding: 24 }}>No flow open. Create or open one from Projects.</div>;
  }

  const nodeTypesWithMenu = {
    genericNode: (props: Record<string, unknown>) => (
      <ComponentNodeCard
        id={String(props.id)}
        data={props.data as FlowNode["data"]}
        selected={Boolean(props.selected)}
        onMenu={(nodeId, x, y) => setMenu({ nodeId, x, y })}
      />
    ),
    noteNode: (props: Record<string, unknown>) => (
      <div onDoubleClick={() => editNote(String(props.id))}>
        <NoteNodeCard data={props.data as FlowNode["data"]} selected={Boolean(props.selected)} />
      </div>
    ),
  };

  return (
    <ReactFlowProvider>
      <div style={{ width: "100%", height: "100%", display: "flex", flexDirection: "column" }}>
        <div style={{ display: "flex", gap: 8, padding: "8px 12px", borderBottom: "1px solid #e5e7eb", fontFamily: "system-ui, sans-serif", fontSize: 13, alignItems: "center" }}>
          <button type="button" onClick={addNote} disabled={locked}>＋ Note</button>
          <button type="button" onClick={() => alignSelected("left")} disabled={locked}>Align left</button>
          <button type="button" onClick={() => alignSelected("top")} disabled={locked}>Align top</button>
          <button type="button" onClick={() => alignSelected("distribute")} disabled={locked}>Distribute</button>
          <label style={{ display: "flex", gap: 6, alignItems: "center" }}>
            <input
              type="checkbox"
              checked={locked}
              onChange={(e) => setFlow({ ...flow, locked: e.target.checked })}
            />
            Lock flow
          </label>
          <span style={{ color: "#6b7280" }}>zoom {Math.round(zoomLevel * 100)}%</span>
          <button type="button" onClick={() => setShowShortcuts((v) => !v)}>Shortcuts (?)</button>
        </div>

        {showShortcuts && (
          <div style={{ padding: "8px 12px", background: "#111827", color: "#f9fafb", fontSize: 13, fontFamily: "system-ui, sans-serif" }}>
            Ctrl/Cmd+Z undo · Ctrl/Cmd+Shift+Z / Ctrl+Y redo · Delete removes selection · ? toggles this help · Drag edges port-to-port · Click ⋯ on a node for run/inspect/freeze/tool-mode/duplicate/rename/delete
          </div>
        )}
        {inspectText && (
          <pre style={{ margin: 0, padding: 12, background: "#f9fafb", borderBottom: "1px solid #e5e7eb", maxHeight: 220, overflow: "auto", fontSize: 12 }}>
            {inspectText}
            {"\n"}
            <button type="button" onClick={() => setInspectText(null)}>Close</button>
          </pre>
        )}

        <div style={{ flex: 1, minHeight: 0 }} onDragOver={(e) => e.preventDefault()} onDrop={onDrop}>
          <ReactFlow
            nodes={nodes}
            edges={edges}
            onNodesChange={onNodesChange}
            onEdgesChange={onEdgesChange}
            onConnect={onConnect}
            onInit={(instance) => {
              (reactFlow as React.MutableRefObject<unknown>).current = instance;
            }}
            onMoveEnd={(_, vp) => setZoomLevel(vp.zoom)}
            onNodeClick={(_, node) => setSelectedNode(node.id)}
            onPaneClick={() => setSelectedNode(null)}
            nodesDraggable={!locked}
            nodesConnectable={!locked}
            elementsSelectable={!locked ? true : false}
            fitView
            // eslint-disable-next-line @typescript-eslint/no-explicit-any
            nodeTypes={nodeTypesWithMenu as any}
            proOptions={{ hideAttribution: true }}
          >
            <Background />
            <Controls />
            <MiniMap pannable zoomable />
          </ReactFlow>
        </div>

        {menu && (
          <div
            style={{
              position: "fixed",
              left: menu.x,
              top: menu.y,
              background: "#fff",
              border: "1px solid #d1d5db",
              borderRadius: 8,
              boxShadow: "0 10px 30px rgba(0,0,0,.15)",
              padding: 6,
              zIndex: 50,
              fontFamily: "system-ui, sans-serif",
              fontSize: 13,
              minWidth: 200,
            }}
          >
            {(nodeActions(menu.nodeId) ?? []).map((action) => (
              <button
                key={action.label}
                type="button"
                onClick={() => {
                  setMenu(null);
                  action.run();
                }}
                style={{ display: "block", width: "100%", textAlign: "left", padding: "6px 8px", background: "transparent", border: "none", cursor: "pointer" }}
              >
                {action.label}
              </button>
            ))}
            <button
              type="button"
              onClick={() => setMenu(null)}
              style={{ display: "block", width: "100%", textAlign: "left", padding: "6px 8px", background: "transparent", border: "none", cursor: "pointer", color: "#6b7280" }}
            >
              Close
            </button>
          </div>
        )}
      </div>
    </ReactFlowProvider>
  );
}
