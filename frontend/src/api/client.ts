// Typed API client over the CrysFlow OpenAPI document. All responses are
// JSON; errors follow the treed {error:{type,message,details}} shape.

export interface ApiErrorBody {
  error: { type: string; message: string; details: Record<string, unknown> };
}

export class ApiError extends Error {
  status: number;
  type: string;
  details: Record<string, unknown>;
  constructor(status: number, body: ApiErrorBody | null) {
    super(body?.error?.message ?? `HTTP ${status}`);
    this.status = status;
    this.type = body?.error?.type ?? "http_error";
    this.details = body?.error?.details ?? {};
  }
}

function parseBody(text: string): unknown {
  if (!text) return null;
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

async function request<T>(method: string, path: string, body?: unknown): Promise<T> {
  // Attach the session API key on every call: several surfaces (flow save,
  // variables, key management) are admin-gated and accept `x-api-key`. The
  // key lives in sessionStorage (see editorStore) — read directly here to
  // avoid a client<->store import cycle.
  const apiKey = sessionStorage.getItem("crysflow.api_key") ?? "";
  const headers: Record<string, string> = {
    ...(body !== undefined ? { "Content-Type": "application/json" } : {}),
    ...(apiKey ? { "x-api-key": apiKey } : {}),
  };
  const res = await fetch(path, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  const parsed = parseBody(text);
  if (!res.ok) throw new ApiError(res.status, parsed as ApiErrorBody | null);
  return parsed as T;
}

export interface FlowSummary {
  id: string;
  name: string;
  description: string;
  tags: string[];
  folder_id: string | null;
  flow_type: string;
  locked: boolean;
  mcp_enabled: boolean;
  webhook: boolean;
  version: number;
  nodes: number;
  edges: number;
}

export interface Folder {
  id: string;
  name: string;
  description: string | null;
}

export interface ComponentParam {
  name: string;
  display_name: string;
  _input_type: string;
  type: string;
  required: boolean;
  advanced: boolean;
  show: boolean;
  list: boolean;
  input_types: string[] | null;
  global_variable: string | null;
  info: string;
  default_value?: unknown;
  options?: string[];
  multiline?: boolean;
  password?: boolean;
  tool_mode?: boolean;
}

export interface ComponentOutput {
  name: string;
  display_name: string;
  method: string;
  types: string[];
  selected: string | null;
  group_outputs: boolean;
  tool_mode: boolean;
}

export interface ComponentDefinition {
  name: string;
  display_name: string;
  description: string;
  icon: string;
  category: string;
  bundle: string;
  version: string;
  runtime: string;
  base_classes: string[];
  params: ComponentParam[];
  outputs: ComponentOutput[];
}

export interface RunResult {
  outputs: Record<string, unknown>;
  duration_ms: number;
  run_id: string;
}

export interface RunSummary {
  id: string;
  flow_id: string;
  session_id: string | null;
  status: string;
  tokens_in: number;
  tokens_out: number;
  started_at: string | null;
  finished_at: string | null;
}

export const api = {
  health: () => request<{ status: string; db: string; version: string }>("GET", "/health"),
  version: () =>
    request<{ name: string; version: string; crystal: string; langchain: string }>("GET", "/api/v1/version"),

  listFlows: (search?: string, folderId?: string) => {
    const qs = new URLSearchParams();
    if (search) qs.set("search", search);
    if (folderId) qs.set("folder_id", folderId);
    const suffix = qs.toString() ? `?${qs}` : "";
    return request<{ flows: FlowSummary[] }>("GET", `/api/v1/flows${suffix}`);
  },
  getFlow: (id: string) => request<Record<string, unknown>>("GET", `/api/v1/flows/${id}`),
  createFlow: (doc: unknown) =>
    request<{ flow: Record<string, unknown> }>("POST", "/api/v1/flows", doc),
  updateFlow: (id: string, doc: unknown) =>
    request<Record<string, unknown>>("PUT", `/api/v1/flows/${id}`, doc),
  deleteFlow: (id: string) => request("DELETE", `/api/v1/flows/${id}`),

  listFolders: () => request<{ folders: Folder[] }>("GET", "/api/v1/folders"),
  createFolder: (name: string, description = "") =>
    request("POST", "/api/v1/folders", { name, description }),
  deleteFolder: (id: string) => request("DELETE", `/api/v1/folders/${id}`),

  listComponents: () =>
    request<{ components: ComponentDefinition[]; categories: Record<string, ComponentDefinition[]> }>(
      "GET",
      "/api/v1/components",
    ),
  getComponent: (type: string) =>
    request<ComponentDefinition>("GET", `/api/v1/components/${type}`),

  validate: (doc: unknown) =>
    request<{ valid: boolean; issues: unknown[] }>("POST", "/api/v1/validate", doc),
  run: (flowId: string, payload: unknown, apiKey?: string) =>
    requestWithKey<RunResult>("POST", `/api/v1/run/${flowId}`, payload, apiKey),
  listRuns: (flowId?: string, status?: string) => {
    const qs = new URLSearchParams();
    if (flowId) qs.set("flow_id", flowId);
    if (status) qs.set("status", status);
    const suffix = qs.toString() ? `?${qs}` : "";
    return request<{ runs: RunSummary[] }>("GET", `/api/v1/runs${suffix}`);
  },
  getRun: (id: string) => request<Record<string, unknown>>("GET", `/api/v1/runs/${id}`),

  listApiKeys: () =>
    request<{ api_keys: { id: string; name: string; flow_id: string | null }[] }>(
      "GET",
      "/api/v1/api-keys",
    ),
  createApiKey: (name: string, flowId?: string) =>
    request<{ id: string; key: string }>("POST", "/api/v1/api-keys", { name, flow_id: flowId }),
  revokeApiKey: (id: string) => request("DELETE", `/api/v1/api-keys/${id}`),

  listVariables: () => request<{ variables: Record<string, string> }>("GET", "/api/v1/variables"),
  setVariable: (name: string, value: string, secret = true) =>
    request("PUT", `/api/v1/variables/${encodeURIComponent(name)}`, { value, secret }),
  deleteVariable: (name: string) =>
    request("DELETE", `/api/v1/variables/${encodeURIComponent(name)}`),

  snippets: (flowId: string) =>
    request<{ snippets: Record<string, string> }>("GET", `/api/v1/flows/${flowId}/snippets`),
};

// fetch with an optional x-api-key header (run endpoints enforce it when
// keys exist). Kept separate so SSE streaming can attach the same header.
async function requestWithKey<T>(
  method: string,
  path: string,
  body: unknown,
  apiKey?: string,
): Promise<T> {
  const res = await fetch(path, {
    method,
    headers: {
      "Content-Type": "application/json",
      ...(apiKey ? { "x-api-key": apiKey } : {}),
    },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  const parsed = parseBody(text);
  if (!res.ok) throw new ApiError(res.status, parsed as ApiErrorBody | null);
  return parsed as T;
}
