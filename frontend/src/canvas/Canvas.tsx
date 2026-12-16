import React, { useCallback, useMemo, useRef } from "react";
import {
  ReactFlow,
  ReactFlowProvider,
  Background,
  Controls,
  MiniMap,
  applyEdgeChanges,
  applyNodeChanges,
  addEdge,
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
import type { FlowDocument, FlowNode, FlowEdge, FlowTemplateField } from "../api/flowTypes";
import { edgeId, portColor, shortId } from "../api/flowTypes";
import { api } from "../api/client";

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

function ComponentNodeCard({ data, selected }: { data: FlowNode["data"]; selected?: boolean }) {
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
      <div style={{ fontWeight: 600, marginBottom: 4 }}>{data.node.display_name}</div>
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

const nodeTypes = { genericNode: ComponentNodeCard as never };

export default function Canvas({ definitions }: CanvasProps) {
  const flow = useEditorStore((s) => s.flow);
  const setFlow = useEditorStore((s) => s.setFlow);
  const setSelectedNode = useEditorStore((s) => s.setSelectedNode);
  const reactFlow = useRef<import("@xyflow/react").ReactFlowInstance | null>(null);

  const nodes = useMemo<Node[]>(() => ((flow?.data.nodes ?? []) as unknown) as Node[], [flow]);
  const edges = useMemo<Edge[]>(() => ((flow?.data.edges ?? []) as unknown) as Edge[], [flow]);

  const onNodesChange = useCallback(
    (changes: NodeChange[]) => {
      if (!flow) return;
      const next = applyNodeChanges(changes, nodes) as unknown as FlowNode[];
      setFlow({ ...flow, data: { ...flow.data, nodes: next } });
    },
    [flow, nodes, setFlow],
  );

  const onEdgesChange = useCallback(
    (changes: EdgeChange[]) => {
      if (!flow) return;
      const next = applyEdgeChanges(changes, edges) as unknown as FlowEdge[];
      setFlow({ ...flow, data: { ...flow.data, edges: next } });
    },
    [flow, edges, setFlow],
  );

  const onConnect = useCallback(
    (connection: Connection) => {
      if (!flow || !connection.source || !connection.target || !connection.sourceHandle || !connection.targetHandle) return;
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
      setFlow({ ...flow, data: { ...flow.data, edges: [...flow.data.edges, edge] } });
    },
    [flow, setFlow],
  );

  const onDrop = useCallback(
    (event: React.DragEvent) => {
      event.preventDefault();
      if (!flow) return;
      const type = event.dataTransfer.getData("application/crysflow-component");
      const def = definitions.find((d) => d.name === type);
      if (!def) return;
      const position = reactFlow.current?.screenToFlowPosition({
        x: event.clientX,
        y: event.clientY,
      }) ?? { x: 100, y: 100 };
      const node = definitionToNode(def, position.x, position.y);
      setFlow({ ...flow, data: { ...flow.data, nodes: [...flow.data.nodes, node] } });
    },
    [flow, definitions, setFlow],
  );

  if (!flow) {
    return <div style={{ padding: 24 }}>No flow open. Create or open one from Projects.</div>;
  }

  return (
    <ReactFlowProvider>
      <div
        style={{ width: "100%", height: "100%" }}
        onDragOver={(e) => e.preventDefault()}
        onDrop={onDrop}
      >
        <ReactFlow
          nodes={nodes}
          edges={edges}
          onNodesChange={onNodesChange}
          onEdgesChange={onEdgesChange}
          onConnect={onConnect}
          onInit={(instance) => {
            (reactFlow as React.MutableRefObject<unknown>).current = instance;
          }}
          onNodeClick={(_, node) => setSelectedNode(node.id)}
          onPaneClick={() => setSelectedNode(null)}
          fitView
          nodeTypes={nodeTypes}
          proOptions={{ hideAttribution: true }}
        >
          <Background />
          <Controls />
          <MiniMap pannable zoomable />
        </ReactFlow>
      </div>
    </ReactFlowProvider>
  );
}
