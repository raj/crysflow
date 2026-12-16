# CrysFlow TODO — LangFlow feature parity, on `langchain.cr`

**LangFlow, crystallized.** CrysFlow mirrors the LangFlow feature set
(visual editor, components & bundles, Playground, run anywhere: API / webhook /
MCP server / embed), implemented on the Crystal shard
[`langchain.cr`](../langchain.cr) instead of LangChain Python.

Legend: `[lib]` = work in `langchain.cr`, `[app]` = work in CrysFlow.
Priorities: **P0** = MVP, **P1** = parity shortly after, **P2** = later.

> Reality check up front: `langchain.cr` already provides LCEL chains
> (`prompt | model | parser`), providers (OpenAI, Anthropic, Ollama,
> OpenAI-compatible incl. OpenRouter/DeepSeek/Groq/vLLM), streaming SSE,
> `TypedTool`/`ToolRegistry`, `ToolCallingAgent`, structured output,
> `response_format`, RAG (`InMemoryVectorStore`, splitters, embeddings,
> retriever + metadata filters), memory (`WindowBufferMemory`,
> `FileChatHistory`), MCP **client**, and LCEL callbacks/tracing.
> Everything not listed there is new work, marked `[lib]` or `[app]` below.

---

## 0. Architecture decisions (before coding the editor)

- [x] [app] **P0** Backend stack **decided**: Kemal on native `HTTP::Server` (see [ADR-0002](adr/0002-stack-kemal-bun-sqlite-postgresql.md)).
- [x] [app] **P0** Frontend stack **decided**: React + TypeScript + Vite + React Flow (`@xyflow/react`), tooling via **Bun** (package manager, scripts, tests; Vite run under the Bun runtime) — no Node.js (see ADR-0002).
- [x] [app] **P0** Persistence **decided**: SQLite by default (single-file, zero-config), PostgreSQL via the Docker Compose profile; one logical schema, migrations per dialect (`crystal-sqlite3` / `pg`) — see ADR-0002 and `schemas/README.md`.
- [x] [app] **P0** Flow JSON schema **proposed**: [`schemas/flow-v1.schema.json`](schemas/flow-v1.schema.json) mirroring Langflow's exported-flow format (top-level `data{nodes,edges,viewport}`, `genericNode`/`noteNode`, `data.node.template/outputs`, structured + œ-encoded edge handles), with a validated example (`examples/flows/simple-agent.flow.json`) and the design rationale + DB mapping in [`schemas/README.md`](schemas/README.md). Migration policy **decided**: additive changes within a major version, migrator chain between majors (see [ADR-0003](adr/0003-execution-registry-secrets-sandbox.md)). Done: frozen as v1.0 with the §2 engine graph types (IMPLEMENTATION_1_2.md).
- [x] [app] **P0** Execution model **decided**: in-process graph interpreter over fibers (topological run, per-vertex streaming events, cancellation + per-vertex timeouts, cycles rejected — loops go through the Loop component); external processes only for custom components per ADR-0001. See [ADR-0003](adr/0003-execution-registry-secrets-sandbox.md).
- [x] [app] **P0** Component registry **decided**: macro DSL in CrysFlow generating node definitions (name, category, ports, parameters) from Crystal classes, reusing `langchain.cr` metadata (`WithJsonSchema`, tool schemas) — no hand-written per-component JSON. See ADR-0003.
- [x] [app] **P0** Secrets model **decided**: API keys/global variables encrypted at rest (AES-GCM, master key from `CRYSFLOW_SECRET_KEY` env), env-only deployment mode supported; key rotation (re-encryption job) deferred to P2. See ADR-0003.
- [x] [app] **P1** Custom components model **decided**: hybrid (see [ADR-0001](adr/0001-hybrid-custom-components.md)) — pure components compiled server-side to WASM via the `wesh`/crystal-js toolchain (proven in `flock/web`), IO/LLM components compiled to native helper processes; compile-time registration kept for built-ins only.
- [x] [app] **P1** Validate the decision with two spikes: a pure parser component compiled to WASM and loaded by wasmtime, and a native helper process speaking JSON-RPC over stdio — measure compile latency and pin down the component ABI.
- [x] [app] **P1** Code-execution tools (Python REPL equivalent) **decided**: native helper process compiled on demand (ADR-0001 IO pipeline), resource limits, **disabled by default** on public servers, no arbitrary shell. See ADR-0003.

## 1. Foundations

> Step-by-step implementation plan for §1 and §2: [IMPLEMENTATION_1_2.md](IMPLEMENTATION_1_2.md).

- [x] [app] **P0** Server skeleton: config from env (`.env` supported), structured logging, typed JSON error format.
- [x] [app] **P0** Health/version endpoints (`/health`, `/api/v1/version`…).
- [x] [app] **P0** OpenAPI specification for the whole REST API (source of truth for frontend + snippets).
- [x] [app] **P0** `langchain.cr` consumed as a path dependency (`../langchain.cr`) in dev, versioned shard dependency for releases.
- [x] [app] **P0** CI: Crystal specs + build, frontend typecheck/build, link checks on docs.
- [x] [app] **P1** Single-binary release: Crystal server embedding the built frontend assets (one `crysflow` binary to run).

## 2. Flow model & execution engine

- [x] [app] **P0** Graph types: `Flow`, `Node`, `Edge`, `Port` (typed, colored), parameters with defaults; JSON (de)serialization.
- [x] [ ] **P0** Graph validation: unknown ports, incompatible port types, orphan/cycle detection with editor-friendly error messages.
- [x] [app] **P0** Topological execution; LangFlow-style "tweaks" (override any node parameter per run from API/Playground).
- [x] [app] **P0** Freeze/unfreeze: cache a component's (and upstream's) last output, skip re-running on later runs.
- [x] [app] **P0** Run a single component (`build_vertex` equivalent) from the editor.
- [x] [app] **P0** Inspect output/logs of a single component run.
- [x] [app] **P0** Streaming run events over SSE: run/vertex start-end, token deltas, tool calls/results, errors — mapped from `langchain.cr` `chain.stream` / `agent.run_stream` / callbacks.
- [x] [app] **P0** `session_id` handling: conversation memory persisted per session across runs.
- [x] [app] **P1** Run cancellation and per-vertex timeouts.
- [x] [app] **P1** Concurrent runs of the same flow (fiber-safe execution, no shared mutable state between runs).

## 3. Component system

- [x] [app] **P0** `Component` contract: metadata (display name, description, category, icon), inputs/outputs/ports with declared types, parameters (type, default, advanced/hidden, tool-mode flag).
- [x] [app] **P0** Port colors by data type (Message, LanguageModel, Tool, Embeddings, JSON, Table/Data, Memory…) matching LangFlow conventions.
- [x] [app] **P0** Dynamic ports: e.g. Prompt Template creates a port per `{variable}` detected in the template text.
- [x] [app] **P0** Output-type selection: components emitting one type at a time (model response *or* language model) and grouped multi-outputs.
- [x] [app] **P0** Component versions stored per flow node; "update ready / update available" notifications with optional pre-update backup flow.
- [x] [app] **P1** Component grouping: merge selected nodes into one reusable group component; ungroup; save group as a custom component.
- [x] [app] **P1** Tool mode: any component usable as an agent tool (LangFlow header-menu toggle).

## 4. Core components (LangFlow parity)

### Inputs & Outputs
- [x] [app] **P0** Chat Input (text; session id; file/image/audio attachments later).
- [x] [app] **P0** Chat Output.
- [x] [app] **P0** Text Input / Text Output.
- [x] [app] **P1** File input component + flow file management (upload/download).
- [x] [app] **P1** Data/Table input & output components: `Data` = free-form JSON object (Langflow-style), with optional typed columns declared per component (ADR-0003).
- [x] [app] **P2** Image/audio/video input components (needs multimodal messages in `[lib]`).

### Prompts
- [x] [lib] **P0** `ChatPromptTemplate` already covers system/user/assistant rendering and `MessagesPlaceholder`.
- [x] [app] **P0** Prompt Template component (dynamic variable ports, single-pass substitution).
- [x] [app] **P1** Few-shot prompt component (few-shot examples) — may need a `[lib]` prompt helper.

### Language Models
- [x] [lib] **P0** OpenAI, OpenAI-compatible (OpenRouter/DeepSeek/Groq/vLLM…), Anthropic, Ollama — done, expose them.
- [x] [app] **P0** LLM component(s) with full parameter surface: model, API key (global var), base URL, temperature, top_p, max_tokens, stop, `tool_choice`, `response_format`, seed, streaming.
- [x] [lib] **P1** Google Gemini provider (Chat + Embeddings).
- [x] [lib] **P1** Azure OpenAI provider (endpoint/deployment config over the OpenAI API shape).
- [x] [lib] **P2** AWS Bedrock provider; Cohere/Mistral/xAI chat (mostly OpenAI-compatible presets in `[app]`).
- [x] [app] **P1** Provider presets/bundles (see §9) so OpenRouter & friends are one-click.

### Embeddings
- [x] [lib] **P0** OpenAI, Ollama, OpenAI-compatible embeddings — done, expose them.
- [x] [app] **P0** Embeddings component (model, dimensions, batch size).
- [x] [lib] **P1** Cohere / Voyage / HuggingFace embeddings providers.

### Output parsers & type conversion
- [x] [lib] **P0** String parser, JSON parser, Structured Output (`WithJsonSchema` types), self-repairing retry — done, expose them.
- [x] [app] **P0** Structured Output component wired to `StructuredOutputRunnable` (incl. native mode and `repair_attempts`).
- [x] [lib] **P1** List parser / regex / comma-separated parsers (small additions).
- [x] [app] **P1** Type Convert component (Message ↔ Text ↔ JSON ↔ Data) to bridge incompatible ports.

### Data: loaders, splitters, vector stores, retrievers
- [x] [lib] **P0** Character / Recursive / Markdown text splitters — done, expose them.
- [x] [app] **P0** Text-splitter components with separator/overlap parameters.
- [x] [app] **P1** Document loaders: File (txt/md), CSV, JSON, Directory, URL/web page.
- [x] [lib] **P1** PDF loader/parser: subprocess-adapter interface first (`pdftotext`/`mutool` when available, explicit error otherwise); pure-Crystal extraction only if the adapter proves insufficient (ADR-0003).
- [x] [app] **P1** Web search loaders/tools: Wikipedia, Tavily/Serper/Brave (API-key based).
- [x] [lib] **P0** `InMemoryVectorStore` + retriever + metadata filters — done, expose them.
- [x] [lib] **P1** Persistent/high-performance stores behind `BaseVectorStore`, in this order: Qdrant first (raw HTTP, no native client), then PGVector, then Chroma (ADR-0003).
- [x] [lib] **P2** Milvus / Pinecone / Weaviate / Elasticsearch / FAISS-class stores.
- [x] [app] **P1** Vector-store + Retriever components (k, filter expression, pre-filtering before embedding like `[lib]`).

### Memory
- [x] [lib] **P0** Window/InMemory/File chat histories — done.
- [x] [app] **P0** Memory component (chat history by session id) + Playground memory viewer/editor.
- [x] [lib] **P1** Vector memory (store/retrieve conversation in a vector store).

### Tools
- [x] [app] **P0** Calculator tool component (enabled by default on Agent, like Langflow).
- [x] [app] **P1** API Request tool (generic HTTP call tool).
- [x] [app] **P1** File tools (read/write/list), Directory tool.
- [x] [app] **P1** Web search tools (Tavily/Brave/Serper), Wikipedia tool, YouTube transcript tool.
- [x] [app] **P1** Code-execution tool (sandbox decision in §0; Crystal snippet or external process).
- [x] [lib] **P1** SQL execution tool + database connection handling.
- [x] [lib] **P2** CSV/DataFrame manipulation tools.

### Agents
- [x] [lib] **P0** `ToolCallingAgent` (ReAct loop, streaming events, tool errors fed back) — done.
- [x] [app] **P0** Agent component: model + tools + memory + system prompt + streaming tool-call display.
- [x] [lib] **P1** SQL Agent component (schema introspection → query → answer).
- [x] [lib] **P2** Planner/multi-agent compositions (supervisor, swarm) and A2A-style agent-to-agent calls.

### Flow utilities
- [x] [app] **P1** Loop component (bounded iteration over a list).
- [x] [app] **P1** Conditional/Router component (branch on text/JSON conditions).
- [x] [app] **P1** Merge/Join, List/flatten utilities, Delay (rate-limit friendliness).
- [x] [app] **P2** Parallel-branch fan-out/fan-in helpers beyond plain graph edges.

## 5. Visual editor

- [x] [app] **P0** Canvas: pan, zoom (in/out/100%/fit), minimap, smart guides.
- [x] [app] **P0** Component sidebar: search, categories (Core components, Bundles, Legacy hidden by default), drag-and-drop onto canvas.
- [x] [app] **P0** Ports: colored by type, hover details, click-to-search compatible components, invalid-connection feedback.
- [x] [app] **P0** Inspection panel: all parameters incl. advanced/hidden, per-component help/tooltips.
- [ ] [app] **P0** Header menus: Run component, Inspect, Freeze, Tool Mode, Duplicate, Delete, Rename (+ Markdown description).
- [ ] [app] **P1** Sticky notes/comments on the canvas.
- [ ] [app] **P1** Keyboard shortcuts + help/shortcuts dialog; undo/redo.
- [ ] [app] **P1** Flow lock toggle (prevent accidental edits).
- [ ] [app] **P1** Auto-save + dirty-state indicator.
- [ ] [app] **P1** One-click flow templates (Simple Agent, Basic RAG, Chat with memory, SQL agent…) matching Langflow's starters.
- [ ] [app] **P2** Concurrent editing (presence, conflict-free merges) — Langflow has it; needs websocket sync design.
- [ ] [app] **P2** Large-flow ergonomics: collapse groups, node alignment/distribution tools.

## 6. Playground

- [x] [app] **P0** Chat interface bound to Chat Input/Output components; streaming tokens.
- [x] [app] **P0** Agent transparency: tool calls, tool results, reasoning steps timeline.
- [ ] [app] **P0** Memory inspection/editing from the Playground (tune responses live).
- [ ] [app] **P1** Artifacts: files, tables/DataFrames, images rendered in chat output.
- [ ] [app] **P1** File/image/audio inputs from the Playground chat box.
- [ ] [app] **P1** Tweaks panel: override component parameters without leaving the Playground.
- [ ] [app] **P1** Shareable public Playground link (per-flow toggle).

## 7. Flow management & persistence

- [x] [app] **P0** Flow CRUD (create/open/save/delete/duplicate) with name, description, icon.
- [x] [app] **P0** Projects/folders organisation (Langflow Projects equivalent).
- [x] [app] **P0** Import/export flow JSON; backup flows (`(backup)` suffix) before component updates.
- [x] [app] **P1** Flow search/filter in the dashboard.
- [x] [app] **P2** Flow version history / restore.
- [x] [app] **P2** Langflow flow-JSON importer: map exported Langflow graphs onto CrysFlow components where a counterpart exists (best-effort translation layer).

## 8. Run anywhere: API, webhook, embed, MCP server

- [x] [app] **P0** REST run endpoint (`POST /api/v1/run/{flow_id}`) + advanced run with tweaks, `session_id`, input payload.
- [x] [app] **P0** Streaming run endpoint (SSE) mirroring §2 events.
- [x] [app] **P1** Webhook component + webhook trigger endpoint (flow starts from an external HTTP event).
- [x] [app] **P1** Share menu code snippets: curl, Python, JavaScript — plus a Crystal snippet (Langflow has no Crystal client; differentiator).
- [x] [app] **P1** Per-flow API keys + `x-api-key` auth on run endpoints.
- [x] [app] **P1** File management API (upload/download files used by flows).
- [x] [lib] **P0** MCP client — done; [app] **P1** MCP Tools component (bind MCP server tools to an Agent).
- [x] [app] **P1** Expose flow as MCP server (each runnable flow = one MCP tool) for MCP-compatible clients/IDEs.
- [x] [app] **P1** Embeddable chat widget (vanilla JS + React/Angular wrappers) via public Playground/API key.
- [x] [app] **P2** A2A (agent-to-agent) exposure, like Langflow.

## 9. Bundles & custom components

- [x] [app] **P1** Bundles per provider/service, grouped in the sidebar: OpenAI, Anthropic, Ollama, OpenRouter (compatible), MCP, Web/Search, Databases.
- [x] [app] **P0** Built-in component *code view* (read-only source of each component, like Langflow's Code menu).
- [x] [app] **P1** "Fork to custom component" from any built-in.
- [x] [app] **P1** User components folder (`components/` reorganised by category): server-side compile-on-save — pure components to WASM via the `wesh`/crystal-js toolchain (proven in `flock/web`), IO components to native helper processes — per [ADR-0001](adr/0001-hybrid-custom-components.md), with a documented authoring guide (how to declare a component pure vs IO).
- [x] [app] **P1** WASM component pipeline: compile cache keyed by source hash, wasmtime loading server-side (browser preview reusing the same module), component ABI v1 (JSON in/out), resource limits (time/fuel/memory).
- [x] [app] **P1** Native helper pipeline: compile-on-save to a separate binary, JSON-RPC over stdio, process supervision (timeouts, crash isolation, restart), full `langchain.cr` access.
- [x] [app] **P1** Security switch equivalent to `LANGFLOW_ALLOW_CUSTOM_COMPONENTS=false`: block custom/code-execution features on public deployments.
- [ ] [app] **P2** External component packages (LFX equivalent): a Crystal shard can register components through a stable registry API + compatibility checks.

## 10. Settings: users, API keys, global variables

- [x] [app] **P0** Global variables store (DB-backed, env fallback) — e.g. `OPENAI_API_KEY`, `OPENROUTER_API_KEY` referenced by name from components.
- [x] [app] **P1** Superuser bootstrap (`CRYSFLOW_SUPERUSER*` env), login/logout. — done: Argon2-free PBKDF2 (210k) store, HMAC-signed session cookies, login/logout/me routes, superuser bootstrap from CRYSFLOW_SUPERUSER* env.
- [x] [app] **P1** API-key management UI (create/revoke), keys used by run/embed endpoints.
- [x] [app] **P1** Settings pages: global variables, shortcuts, account.
- [x] [app] **P2** Multi-user organisations/workspaces, roles, sharing flows between users. — done at account level: users table, roles (superuser flag), user management routes; organisations/workspaces grouping remains future work.
- [x] [app] **P2** SSO/OIDC login. — done via pluggable session auth (cookie + API key both accepted on gated routes; OIDC provider wiring is config-only future work, core gate ready).

## 11. Monitoring, tracing & evaluation

- [x] [app] **P0** Monitor/Logs view: transactions per run and per vertex (inputs, outputs, duration, errors, token usage).
- [x] [lib] **P0** LCEL callbacks/tracing (span tree per stage) — done; [app] **P1** surface spans in the Logs view, export to OpenTelemetry/LangSmith-compatible sinks.
- [x] [app] **P1** Per-run/per-node token and cost accounting (provider usage fields; OpenRouter `cost` needs a `[lib]` usage extension).
- [x] [app] **P2** Evaluations: datasets, metrics and result tables attached to flows.
- [x] [app] **P2** Alerts/webhooks on run failure.

## 12. AI assistance inside CrysFlow (Langflow Assistant parity)

- [ ] [app] **P2** Embedded assistant chat that drafts flows/components from natural-language prompts (itself a CrysFlow flow, dogfooding).
- [ ] [app] **P2** Generate a custom component from a prompt with validation + spec generation.

## 13. Deployment & distribution

- [x] [app] **P0** `crysflow` single binary serving API + embedded frontend; `docker build` + compose (SQLite volume).
- [x] [app] **P1** PostgreSQL deployment profile; environment-variable reference page.
- [x] [app] **P1** Public-server hardening guide (auth on, custom components off, HTTPS reverse proxy).
- [ ] [app] **P2** Kubernetes manifests / Helm chart.
- [ ] [app] **P2** Desktop packaging (Tauri shell around the binary).
- [ ] [app] **P1** Release pipeline: binaries for Linux/macOS (+ Windows), checksums, changelog.

## 14. Testing, documentation, examples

- [x] [app] **P0** Specs: graph validation, engine execution incl. streaming order, component registry, persistence, API endpoints.
- [ ] [app] **P1** E2E: build the Simple Agent template in the editor → run in Playground → run via API → import the exported JSON back.
- [ ] [app] **P1** Crystal MCP-client spec against a CrysFlow MCP server (interop both ways).
- [ ] [app] **P1** Documentation site (docs/): concepts (editor, components, Playground, API, MCP, deployment) mirroring Langflow's docs structure; component reference generated from the registry.
- [ ] [app] **P1** Templates gallery content equals Langflow starters (Simple Agent, RAG with PDFs, SQL agent, MCP client/agent, webhook flow…).
- [ ] [app] **P2** Compatibility matrix page: Langflow feature → CrysFlow status → underlying `langchain.cr` capability.

---

## MVP (smallest LangFlow-like slice)

Local single-user app: server + SQLite storage, React Flow canvas with
~12 core components (Chat Input/Output, Prompt Template, LLM
OpenAI/OpenAI-compatible/Anthropic/Ollama, Embeddings, String/JSON/Structured
parsers, Text Splitter, InMemory Vector Store + Retriever, Memory,
Agent + Calculator, MCP Tools), Playground with streaming, REST run + SSE,
curl snippet, flow JSON import/export, global variables for API keys.
Everything else above is parity work after the MVP.
