// Flow document types mirroring schemas/flow-v1.schema.json (Langflow shape).

export interface FlowFieldValue {
  [key: string]: unknown;
}

export interface FlowTemplateField {
  _input_type?: string;
  name?: string;
  display_name?: string;
  info?: string;
  type?: string;
  value?: unknown;
  global_variable?: string;
  required?: boolean;
  show?: boolean;
  advanced?: boolean;
  list?: boolean;
  multiline?: boolean;
  password?: boolean;
  placeholder?: string;
  options?: string[];
  input_types?: string[];
  [key: string]: unknown;
}

export interface FlowOutput {
  name: string;
  display_name?: string;
  method?: string;
  types?: string[];
  selected?: string | null;
  group_outputs?: boolean;
  tool_mode?: boolean;
  cache?: boolean;
  allows_loop?: boolean;
  value?: string;
  [key: string]: unknown;
}

export interface FlowNodeData {
  id: string;
  type: string;
  showNode?: boolean;
  selected_output?: string | null;
  node: {
    name: string;
    display_name: string;
    description?: string;
    icon?: string;
    base_classes?: string[];
    field_order?: string[];
    frozen?: boolean;
    tool_mode?: boolean;
    minimized?: boolean;
    edited?: boolean;
    template: { _type?: string; [field: string]: FlowTemplateField | string | undefined };
    outputs?: FlowOutput[];
    metadata?: { module?: string; code_hash?: string; runtime?: string };
    [key: string]: unknown;
  };
  [key: string]: unknown;
}

export interface FlowNode {
  id: string;
  type: "genericNode" | "noteNode";
  position: { x: number; y: number };
  measured?: { width: number; height: number };
  width?: number;
  height?: number;
  selected?: boolean;
  dragging?: boolean;
  data: FlowNodeData;
}

export interface FlowEdgeData {
  sourceHandle: { dataType: string; id: string; name: string; output_types: string[] };
  targetHandle: { fieldName: string; id: string; inputTypes: string[]; type: string };
}

export interface FlowEdge {
  id: string;
  source: string;
  target: string;
  sourceHandle: string;
  targetHandle: string;
  className?: string;
  animated?: boolean;
  selected?: boolean;
  data: FlowEdgeData;
}

export interface FlowViewport {
  x: number;
  y: number;
  zoom: number;
}

export interface FlowGraph {
  nodes: FlowNode[];
  edges: FlowEdge[];
  viewport: FlowViewport;
}

export interface FlowDocument {
  name: string;
  description?: string;
  id?: string | null;
  tags?: string[];
  icon?: string | null;
  icon_bg_color?: string | null;
  endpoint_name?: string | null;
  folder_id?: string | null;
  is_component?: boolean;
  locked?: boolean;
  mcp_enabled?: boolean;
  webhook?: boolean;
  a2a_enabled?: boolean;
  flow_type?: "workflow" | "agent";
  crysflow_version?: string;
  data: FlowGraph;
  [key: string]: unknown;
}

// Port colors by data type (Langflow conventions).
export function portColor(dataType: string): string {
  switch (dataType) {
    case "Message":
      return "#6366f1"; // indigo
    case "LanguageModel":
      return "#d946ef"; // fuchsia
    case "Tool":
      return "#06b6d4"; // cyan
    case "Embeddings":
      return "#10b981"; // emerald
    case "Memory":
      return "#f97316"; // orange
    case "JSON":
      return "#ef4444"; // red
    case "Table":
      return "#ec4899"; // pink
    default:
      return "#9ca3af"; // gray / unknown
  }
}

// React-Flow handle encoding used by Langflow exports: JSON with quotes -> œ.
export function encodeHandle(handle: unknown): string {
  return JSON.stringify(handle).replaceAll('"', "œ");
}

// Inverse of encodeHandle: œ -> " then JSON.parse (null on failure). Used to
// recover the plain port ids when rendering loaded edges on the canvas.
export function decodeHandle(encoded: string | undefined | null): Record<string, unknown> | null {
  if (!encoded) return null;
  try {
    return JSON.parse(encoded.replaceAll("œ", '"')) as Record<string, unknown>;
  } catch {
    return null;
  }
}

export function edgeId(source: string, sourceHandle: FlowEdgeData["sourceHandle"],
                       target: string, targetHandle: FlowEdgeData["targetHandle"]): string {
  return `xy-edge__${source}${encodeHandle(sourceHandle)}-${target}${encodeHandle(targetHandle)}`;
}

export function shortId(): string {
  // 10 chars of base36 (~62^10): node ids are globally unique enough that
  // copy/drop collisions never reach the server's duplicate-id rejection.
  return Math.random().toString(36).slice(2, 12);
}

export function emptyFlow(name: string): FlowDocument {
  return {
    name,
    description: "",
    tags: [],
    flow_type: "workflow",
    crysflow_version: "1.0",
    data: {
      nodes: [],
      edges: [],
      viewport: { x: 0, y: 0, zoom: 1 },
    },
  };
}
