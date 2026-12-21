# CrysFlow concepts

CrysFlow is a visual flow builder for [`langchain.cr`](../../langchain.cr):
design LLM pipelines on a canvas, run them in the Playground, and deploy
them as APIs, webhooks, embeds or MCP tools. This page mirrors the
Langflow concepts structure.

## Flows and the visual editor

A **flow** is a versioned JSON document (`schemas/flow-v1.schema.json`,
Langflow-compatible): top-level metadata plus `data{nodes, edges, viewport}`.
Nodes are components (`genericNode`) or sticky notes (`noteNode`); edges
carry structured source/target handles. The editor provides pan/zoom,
a searchable component sidebar (Core, Bundles, Legacy hidden by default),
colored typed ports, click-to-search compatible components, an inspection
panel with every parameter (advanced settings collapsed), freeze/tool-mode/
run/inspect header actions, renaming with Markdown descriptions, keyboard
shortcuts, undo/redo, flow locking and debounced auto-save.

## Components

Every node instance is built from a **component definition** produced by
the macro DSL (`src/crysflow/components/`): metadata (display name,
description, category, icon), parameters (`Param`, rendered from the
template fields) and declared outputs. Components have a version; the
editor flags `update ready` (non-breaking) vs `update available`
(breaking) snapshots, with backup flows created before updates.
Components can be **grouped** into a reusable group component and saved
back to the palette, and any component can run in **tool mode** for agents.

Port colors follow Langflow: Message indigo, LanguageModel fuchsia, Tool
cyan, Embeddings emerald, Memory orange, JSON red, Table pink, unknown gray.
Prompt templates use **dynamic ports**: each `{variable}` becomes an input.

### Bundles

Bundles group components by provider/service (OpenAI, Anthropic, Ollama,
OpenAI Compatible incl. OpenRouter presets, MCP, Web/Search, Databases).
**Custom components** follow the hybrid model of ADR-0001: pure
components compile to WASM (Crystal → `wasm32-wasi`, stdio JSON ABI),
IO/LLM components compile to native helpers over stdio JSON-RPC;
built-ins ship compiled into the binary. `CRYSFLOW_ALLOW_CUSTOM_COMPONENTS=false`
disables custom authoring on public deployments.

## Playground

The Playground binds to Chat Input/Output components: streamed tokens,
agent tool calls/results/reasoning timeline, memory inspection and live
tweaks, file/image/audio inputs, and a shareable public link per flow.

## Running flows anywhere

- **API**: `POST /api/v1/run/{flow_id}` (plus `/stream` SSE), tweaks and
  `session_id`, `x-api-key` auth; copy-paste snippets (curl, Python,
  JavaScript, **Crystal**) from the Share menu.
- **Webhook**: `POST /api/v1/webhook/{endpoint_name}` for webhook-enabled flows.
- **MCP server**: `POST /api/v1/mcp` exposes every `mcp_enabled` flow as a
  tool for MCP clients; conversely the MCP Tools wiring lets agents call
  external MCP servers (the lib is an MCP client).
- **Embed**: `GET /embed.js` drops a chat widget into any page.

## Deployment

Single binary (Kemal) serving API + embedded frontend; SQLite by default,
PostgreSQL via the Docker Compose profile. Run records and vertex logs
land in the Monitor view with per-run token accounting. See
`docs/deployment-hardening.md` for the public-server checklist.
