# Implementation plan — §3 to §14 (remainder of TODO.md)

Continues IMPLEMENTATION_1_2.md. §1 (foundations) and §2 (flow engine) are
implemented (78 specs green at the time of writing). This plan covers the
component registry and core components (§3-§4), the editor (§5), the
Playground (§6), flow management (§7), run-anywhere (§8), bundles and
custom components (§9), settings (§10), monitoring (§11), the embedded
assistant (§12), deployment (§13) and tests/docs (§14).

Order is dependency-driven: registry first (everything needs it), then
components, persistence-backed flows, run surfaces, settings/auth, custom
components (with the ADR-0001 spikes), monitoring, editor, playground,
deployment, docs. Each numbered step is one commit; `crystal spec` and
`crystal tool format --check src spec` stay green at every step.

---

## §3 — Component system and registry

### 3.1 Registry data model

`src/crysflow/components/registry.cr`

```crystal
module Crysflow::Components
  # One parameter (template field) of a component definition.
  struct Param
    getter name : String
    getter display_name : String
    getter widget : String        # "StrInput", "IntInput", "FloatInput", "BoolInput",
                                  # "DropdownInput", "MultilineInput", "PromptInput",
                                  # "HandleInput", "SecretInput", "CodeInput"
    getter type : String          # "str", "int", "float", "bool", "other", "prompt", "secret"
    getter default_value : JSON::Any?
    getter global_variable : String?
    getter required : Bool
    getter show : Bool
    getter advanced : Bool
    getter list : Bool
    getter options : Array(String)?
    getter input_types : Array(String)?   # for handle fields
    getter info : String
    getter password : Bool
  end

  # One declared output (port) of a component.
  struct OutputDef
    getter name : String
    getter display_name : String
    getter method : String        # Crystal method the engine calls
    getter types : Array(String)
    getter selected : String?
    getter group_outputs : Bool
    getter tool_mode : Bool
    getter cache : Bool
  end

  # Static definition of a component type, emitted by the macro DSL.
  struct Definition
    getter name : String
    getter display_name : String
    getter description : String
    getter icon : String
    getter documentation : String
    getter category : String
    getter bundle : String        # "" for core, else bundle name
    getter base_classes : Array(String)
    getter params : Array(Param)
    getter outputs : Array(OutputDef)
    getter runtime : String       # "builtin" | "wasm" | "native-helper"
    getter frozen : Bool
    getter legacy : Bool
  end
end
```

`Definition#to_flow_json` — the exact `data.node` snapshot shape of the
flow schema (name, display_name, description, icon, base_classes,
field_order, frozen, tool_mode=false, crysflow_version "1.0",
metadata{module, code_hash="", runtime}, template{_type=Component, …fields},
outputs[…]). Template fields emit `_input_type`, `advanced`, `display_name`,
`dynamic: false`, `info`, `list`, `name`, `password`, `placeholder`, `required`,
`show`, `title_case: false`, `tool_mode: false`, `type`, `value`;
handle fields add `input_types`.

### 3.2 Registration macro DSL

`src/crysflow/components/dsl.cr`

```crystal
# Example authoring (final form):
class OpenAICompatibleLLM < Crysflow::Components::Base
  component "OpenAICompatibleModel",
    display_name: "OpenAI Compatible Model",
    description: "Chat model served by any OpenAI-compatible endpoint.",
    icon: "BrainCircuit",
    category: "Models",
    base_classes: ["LanguageModel", "Message"]

  param :model_name, widget: "DropdownInput", type: "str", required: true,
        default: "openai/gpt-4o-mini", options: [...], info: "..."
  param :api_key, widget: "SecretInput", type: "secret", password: true,
        global_variable: "OPENAI_COMPATIBLE_API_KEY"
  param :base_url, widget: "StrInput", type: "str", default: "https://api.openai.com/v1", advanced: true
  handle :input_value, types: ["Message"], required: true

  output :language_model, display_name: "Language Model", method: "build_model",
         types: ["LanguageModel"], group_outputs: true
  output :model_response, display_name: "Model Response", method: "message_response",
         types: ["Message"], group_outputs: true

  def build_model(inputs) : PortValue ... end
  def message_response(inputs, sink) : PortValue ... end
end
```

Macro responsibilities (compile-time):

- `component` records the definition and registers a factory in
  `Registry::STORE` (a named tuple of type => factory proc gives O(1)
  lookup and compile-time duplicate detection via macro-time error).
- `param` / `handle` append `Param` entries; `handle` forces widget
  `HandleInput`, type `other`, `input_types`.
- `output` appends `OutputDef`; the named instance method must exist
  (checked by the engine at build time through `responds_to?`-style macro
  verification where feasible, otherwise a clear=runtime error listing the
  available outputs).
- `Base` class provides defaults: `definition`, `execute` dispatching to
  the named method by output name (unknown output → `UpstreamError`),
  `fields_from(inputs)` helpers, `upstream_value(inputs, name)` helpers.

Specs (`spec/components/dsl_spec.cr`): a stub component defined with the DSL
produces the expected `Definition` and flow-JSON snapshot; dispatch reaches
the right method; unknown output errors; duplicate registration fails at
compile time (macro error — verified by a `crystal build` negative in a spec
helper script, not in-process).

### 3.3 Registry API and routes

- `Registry`), `Registry.get(type) : Definition?`,
  `Registry.factory(type) : Proc(Component)?`,
  `Registry.all : Array(Definition)` (sorted by category, name),
  `Registry.by_category : Hash(String, Array(Definition))`.
- Routes: `GET /api/v1/components` → `{"components": [definition…], "categories": {…}}`;
  `GET /api/v1/components/{type}` → one definition or 404.
- Endpoint also serves `output_types` per definition for the editor.

Specs: list/get round-trip against a stub definition; 404 shape.

### 3.4 Component contract completion

- `Component#definition` returns the registry `Definition#to_flow_json`
  (the starter components migrate to the DSL in §4; until then their
  hardcoded definitions stay).
- `Base#execute` dispatches on output name; a component class may also
  override `execute` directly (advanced escape hatch).

Specs: dispatch, fallback error message lists outputs.

### 3.5 Versions, grouping helpers, tool mode (model side)

- `Definition#version` (default `"1.0"`); flow nodes snapshot
  `crysflow_version` (already in the schema). The editor compares registry
  vs snapshot versions; backend endpoint `POST /api/v1/flows/{id}/check-updates`
  returns per-node `update_ready | update_available | current` (breaking =
  removed/renamed param or output).
- Grouping is an editor concept stored as a flow-as-component
  (`is_component: true` flows); backend: `POST /api/v1/flows` with
  `is_component=true` registers the flow's graph as a component type
  `Group-<flow_id>` with computed ports (terminal outputs / entrypoint inputs).
  §5 gets the grouping UX; §3 only needs the model + registration.

Specs: version-compare classification; group flow exposes ports.

---

## §4 — Core components (LangFlow parity)

Each component is a DSL class under `src/crysflow/components/`, registered
in `Registry`, with specs. Components read values via `inputs.field_*` and
edges via `inputs.edge_values`; streaming goes through the sink.

### 4a. IO, prompts, models, embeddings, parsers

- **ChatInput / ChatOutput / TextInput / TextOutput** — migrate the §2
  starters to the DSL; ChatInput gains `sender`/`sender_name`/
  `should_store_message` params; Chat/Text Output gain `session_id` param
  (memory writes stay a §4b memory-component concern).
- **PromptTemplate** — params: `template` (prompt, required, multiline,
  dynamic ports from `{var}` detection — the *editor* mirrors ports; the
  backend accepts any fields), `system_message` (optional handle Message).
  Logic: single-pass substitution using `langchain.cr`
  `PromptTemplate` internals (reimplement the substitution here if the
  lib's is not public — check at implementation time), output Message.
  Missing variables → `UpstreamError` listing them.
- **FewShotPrompt** — params: `examples` (JSON list of {input, output} rows,
  advanced code field), prefix/suffix strings. Emits a Message.
  May need a tiny `[lib]`-side helper; prefer implementing in CrysFlow on
  top of `PromptTemplate` to avoid touching the lib.
- **LLM components** (Native providers via `langchain.cr`):
  - `OpenAICompatibleModel` — params: model_name (dropdown incl. free
    `:free` slugs), api_key (secret, `global_variable` per bundle),
    base_url, temperature (advanced, float 0..2 — omitted when unset),
    max_tokens (advanced int), top_p (advanced), stop (advanced list),
    stream (advanced bool, default true). Outputs: `language_model`
    (grouped) + `model_response` (grouped, streams tokens through sink).
  - `OpenAIModel` — thin subclass: base_url fixed to api.openai.com,
    `max_completion_tokens` semantics via subclassing
    `LangChain::Providers::OpenAIChatModel`.
  - `AnthropicModel`, `OllamaModel` — same shape, provider classes from lib.
  - `GeminiModel` + Azure: `[lib]` work — add providers to langchain.cr
    (chat + embeddings for Gemini; Azure endpoint config). Tracked as lib
    commits in this plan (separate repo, tagged release afterwards).
- **Embeddings components** — `OpenAIEmbeddings`, `OllamaEmbeddings`,
  `OpenAICompatibleEmbeddings`: params model_name, api_key (secret),
  base_url (advanced), dimensions (advanced). Output `Embeddings`
  (PortValue value = JSON array of vectors, type "Embeddings").
- **Parsers**: `StringOutputParser` (Message → Message text),
  `JsonOutputParser` (Message → JSON, uses lib sanitizer),
  `StructuredOutput` (typed schema param as JSON string → parsed JSON via
  lib `StructuredOutputRunnable` with `repair_attempts` param, native mode
  param), `ListParser`/`RegexParser` as small lib additions or CrysFlow
  components (comma-separated, regex extract — pure transforms).
- **TypeConvert** — params: target type dropdown (Message/Text/JSON/Data),
  pure transform bridging incompatible ports.

Specs per component: definition snapshot shape; execute happy path with
stubbed transport (lib specs already cover providers; here assert the
component-level mapping: fields → lib constructor args, sink relay,
usage propagation). Network-free: use lib's stub-server pattern or fake
clients injected through the component's test hook.

### 4b. Data, memory, tools, agents, utilities

- **Text splitters**: `CharacterSplitter`, `RecursiveSplitter`,
  `MarkdownSplitter` components wrapping the lib splitters
  (params: separator(s), chunk_size, chunk_overlap, keep_separator bool).
  Input Message/Data → output Data (list of chunks as JSON array).
- **Document loaders**: `FileLoader` (txt/md from flow files §7/§8),
  `CSVLoader`, `JSONLoader`, `DirectoryLoader`, `URLLoader` (HTTP::Client
  GET, strip tags minimally), `PDFLoader` (subprocess adapter:
  `pdftotext`, error names the missing binary).
- **Web search**: `WikipediaLoader` (MediaWiki API), `TavilySearch`,
  `SerperSearch`, `BraveSearch` tools (api key secret params).
- **Vector stores**: `InMemoryVectorStore` component (add_documents input,
  similarity_search output + retriever output) on the lib store;
  `[lib]` Qdrant (HTTP) → PGVector → Chroma behind `BaseVectorStore`,
  each with a component twin. Retriever component: params k, filter JSON.
- **Memory**: `ChatMemory` component wrapping `WindowBufferMemory` /
  `FileChatHistory` by session id (params: session_id, k; backend store
  from config), outputs Memory port; Playground viewer reads the same store.
- **Tools**: `Calculator` (safe arithmetic evaluator — no eval of arbitrary
  code: recursive-descent parser over + - * / % () numbers),
  `ApiRequest` (method/url/headers/body params → status+body),
  `FileTools` (read/write/list under the flow files root, path-jailed),
  `WikipediaTool`, `YouTubeTranscript` (oEmbed + timedtext endpoint),
  `SqlTool` (`[lib]` executor + connection param), `CodeExecution`
  (Crystal snippet compiled to a cached helper binary under
  `~/.cache/crysflow/code/`, JSON-RPC stdio runner, disabled unless
  `allow_code_execution`), `CsvTool` (basic column ops over Data).
- **Agents**: `Agent` component over lib `ToolCallingAgent`
  (params: system_prompt, max_iterations, handle llm/tools/memory;
  streams tokens + tool_call/tool_result through the sink;
  Calculator enabled by default when no tools connected — wait, Langflow
  enables it; CrysFlow: explicit default tool list param `default_tools`),
  `SqlAgent` (schema introspection → query → answer), `MultiAgent`
  ([lib] supervisor composition — if too large, ship as CrysFlow-level
  composition of two Agent components + a router output; decide at
  implementation, flag in code).
- **Utilities**: `Loop` (list input, bounded iterations, emits per-item or
  collected), `ConditionalRouter` (condition JSON/text → true/false branch
  outputs), `Merge`/`Join` (list concat), `Delay` (ms param, cancellation
  aware).

Specs per component group as in 4a.

---

## §5 — Visual editor (frontend)

Stack (ADR-0002): React + TypeScript + Vite, run under **Bun** (no Node);
React Flow (`@xyflow/react`) for the canvas. Layout:

```
frontend/
├── package.json          # bun.lock committed; scripts: dev/build/test/typecheck
├── vite.config.ts
├── index.html
├── public/
└── src/
    ├── main.tsx, App.tsx
    ├── api/client.ts     # typed fetch wrapper over the OpenAPI document
    ├── api/types.ts      # generated-ish types mirroring schemas/flow-v1
    ├── store/            # zustand stores: flow, editor, playground (small, explicit)
    ├── canvas/           # Workspace.tsx (ReactFlow), NodeCard.tsx, NoteNode, ports
    ├── sidebar/          # component palette with search + categories
    ├── inspector/        # parameter panel (all widgets incl. advanced)
    ├── playground/       # chat UI bound to the run/SSE endpoints
    ├── pages/            # Projects list, flow editor page, settings
    └── components/ui/    # shared primitives (buttons, dialogs, toasts)
```

Steps:

- 5.1 Scaffold under Bun (`bun create vite`, add `@xyflow/react`, `zustand`);
  `bun run dev` serves the editor shell; production build served by Kemal
  static assets in dev-mode single-binary (§13).
- 5.2 Canvas: pan/zoom (in/out/100%/fit), minimap, smart guides toggle;
  node dragging; connection validation using port colors + `input_types`
  from definitions; click-empty-canvas and port-click search for compatible
  components; invalid-connection toast with the validator's message.
- 5.3 Sidebar: fetch `/api/v1/components`; search; categories; `Legacy`
  hidden by default with a settings toggle; drag-and-drop and
  click-to-add at canvas center.
- 5.4 Node rendering: header (icon, display name, status dot), body with
  visible params, colored ports from definition outputs/fields
  (grouped outputs get multiple ports; single-output dropdowns get the
  output-type selector), freeze/tool-mode/run/inspect header actions,
  rename (Markdown description), duplicate/delete.
- 5.5 Inspector: every param with its widget (text, number, toggle,
  dropdown, multiline, prompt, secret with global-variable picker,
  code with syntax highlight), advanced section collapsed by default,
  per-field help from `info`; dynamic ports for PromptTemplate variables.
- 5.6 Notes: sticky note nodes (Markdown), add-note button.
- 5.7 Keyboard shortcuts dialog (Settings → Shortcuts + `?`), undo/redo
  (local history stack of flow JSON snapshots), flow lock toggle,
  auto-save (debounced PUT, dirty dot), templates gallery (one-click
  starters from §7 templates).
- 5.8 Concurrent editing: presence via WebSocket (`/ws/flows/:id/presence`
  broadcasts cursor/selection; merge = last-write-wins per node with
  `version_token` conflict → 409 surfaced as a reload prompt). Mark P2;
  the store and ws skeleton land, full CRDT-style merge is out of scope.
- 5.9 Large-flow ergonomics: group/ungroup (shift-drag select), collapse
  groups, align/distribute, zoom-to-fit on selection.

Specs/tests: `bun test` unit tests for store reducers + handle encoding;
typecheck in CI; one Playwright smoke (load editor, add Chat Input + Chat
Output, connect, save) — gated behind `RUN_E2E=1` env like the PG specs.

---

## §6 — Playground

- Chat UI: message list, input box, streaming tokens, tool-call/tool-result
  cards with timelines, error bubbles from `run_failed`.
- Memory viewer/editor: session message list from the Memory component's
  store (endpoint in §8), inline edit/delete, reset session.
- Artifacts rendering: JSON/table blocks, image data URIs, file download
  links for flow files.
- File/image/audio attach in the input box → uploaded via §8 file API →
  passed as `files` in the run payload (components read them at run time).
- Tweaks panel: per-node param overrides sent as `tweaks`.
- Shareable public link: per-flow signed URL (`/p/{flow_id}?k=…`) gating
  the Playground page when `public_playground` is on (flow metadata flag).

Specs: SSE event → UI state reducer units; e2e gated smoke (run Echo flow,
tokens appear, memory persists across two messages).

---

## §7 — Flow management & persistence

- `FlowStore` becomes DB-backed (table `flows` from §1.5): CRUD with
  `folder_id`, `tags`, `icon`/`icon_bg_color`, `endpoint_name` (unique),
  `version` counter + optimistic concurrency (`version_token` returns 409
  on stale saves).
- Routes: `POST/GET /api/v1/flows`, `GET/PUT/DELETE /api/v1/flows/{id}`,
  `POST /api/v1/flows/{id}/duplicate`, folders CRUD (`/api/v1/folders`),
  `GET /api/v1/flows?search=&folder_id=`.
- Import/export: `GET /api/v1/flows/{id}/download` (single JSON),
  `POST /api/v1/flows/download` (zip of flows), `POST /api/v1/flows/upload`
  (import one or many; zip supported), project zip
  (`/api/v1/projects/{folder_id}/download|upload`). Import validates
  against the v1 schema and the semantic validator; unknown components are
  kept with `edited: true` + warning issue, not dropped.
- Templates: starter flows under `templates/` (Simple Agent, Basic RAG,
  Chat with Memory, SQL Agent, MCP Client, Webhook) seeded on first boot
  into a `templates` folder; `POST /api/v1/flows/from-template/{name}`.
- Backups: before component-definition updates, clone to `<name> (backup)`;
  `flow_versions` rows on every save (restore endpoint P1).
- Langflow importer: `POST /api/v1/flows/import/langflow` — maps exported
  Langflow graphs to CrysFlow components by name where a counterpart
  exists (component-name map table), drops the rest with a report.

Specs: CRUD + concurrency 409; zip round-trip; template seeding; importer
on `examples/flows/simple-agent.flow.json` (self-import is identity).

---

## §8 — Run anywhere

- Run endpoints (already in §2.9) gain: per-flow API keys (`x-api-key`
  header; key→flow binding, §10), advanced run payloads (file inputs),
  and `GET /api/v1/runs/{run_id}` polling for long runs.
- Webhook: `WebhookInput` component + `POST /api/v1/webhook/{endpoint_name}`
  injecting the JSON body as the flow's entry value; optional HMAC secret.
- Share snippets: `GET /api/v1/flows/{id}/snippets` returning curl/Python/
  JavaScript/**Crystal** snippets generated from the OpenAPI document +
  the flow's endpoint name and a placeholder API key.
- File API: `POST/GET/DELETE /api/v1/flows/{id}/files[/{file_id}]` (upload,
  list, download, delete), storage on disk under a configured data dir,
  mime sniffing for text/image/pdf.
- MCP Tools component (§4b wiring) + flow-as-MCP-server:
  `POST /api/v1/mcp` (JSON-RPC over HTTP) exposing each `mcp_enabled` flow
  as a tool named by `endpoint_name`, input schema derived from entrypoint
  fields; runs through the same executor with MCP result mapping.
- Embed widget: `GET /embed.js` (vanilla JS chat widget) + small React
  wrapper package in `frontend/embed/`; configurable via
  `data-flow-id`/`data-api-key` attributes; talks to the public
  Playground/run endpoints.
- A2A: minimal agent-card endpoint `GET /api/v1/a2a/{flow_id}/.well-known/agent-card.json`
  + JSON-RPC tasks endpoint reusing the executor (P2 scope).

Specs: API-key gating; webhook round-trip; snippets contain the endpoint;
file upload/download/delete; MCP initialize/tools-list/tools-call against
a seeded echo flow; embed script serves 200 with the flow id baked in.

---

## §9 — Bundles & custom components

- Bundles: `Definition#bundle` groups in the sidebar by provider/service
  (OpenAI, Anthropic, Ollama, OpenRouter-compatible, MCP, Web/Search,
  Databases). Bundle = naming convention + one-click presets:
  *OpenAICompatibleModel bundle* ships preset entries (OpenRouter,
  DeepSeek, Groq, vLLM, Ollama-v1, Together…) each pre-filled
  (model_name/base_url/var name).
- Code view: `GET /api/v1/components/{type}/source` returns the component's
  Crystal source (built-ins ship their template source string alongside
  the definition; generated from the class file at compile time via a
  macro capturing `__FILE__` + read at boot in dev, embedded in release).
- Fork to custom: `POST /api/v1/components/{type}/fork` → creates a custom
  component record from the source panel (§10 settings page lists them).
- Authoring model (ADR-0001 spikes first):
  1. **Spike A (wasm)**: pure parser component compiled with the
     `wesh`/crystal-js toolchain, loaded by wasmtime (Crystal embed via
     `LibWasmtime` FFI shard, pinned version), JSON ABI v1
     (`{"fields":…, "edges":…}` → `{"value":…, "type":…}`), fuel/time limits.
  2. **Spike B (native helper)**: IO component compiled on save to a
     helper binary speaking JSON-RPC over stdio; supervisor with timeouts,
     restart-on-crash, cache by source hash.
  Measure compile latency (cold/warm), finalize ABI v1 docs.
- Pipelines: `CustomComponents::Compiler` (source → artifact cache under
  `~/.cache/crysflow/custom/<hash>/`), `CustomComponents::Loader`
  (registry registration of wasm/native-helper runtimes), authoring guide
  in `docs/concepts-custom-components.md` (pure vs IO declaration).
- Security switch: `CRYSFLOW_ALLOW_CUSTOM_COMPONENTS=false` blocks
  creating/editing custom components and code execution (mirrors
  `LANGFLOW_ALLOW_CUSTOM_COMPONENTS`); enforced at config + routes.
- External packages (LFX equivalent): a Crystal shard may depend on
  `crysflow` and call `Crysflow::Components.register(...)` at boot;
  compatibility check via `crysflow_version` range. Documented, with one
  example package in `examples/custom-package/`.

Specs: bundle presets list; code-view round-trip; fork creates a custom
record; disabled switch → 403 on create; spike harnesses as integration
specs (skipped without the toolchain, like the PG specs).

---

## §10 — Settings: users, API keys, global variables

- Global variables: DB-backed table (encrypted `value`, ADR-0003:
  AES-GCM with `CRYSFLOW_SECRET_KEY`; key rotation = re-encrypt job,
  P2). Routes: `GET/POST/PUT/DELETE /api/v1/variables` (values masked in
  list responses; `?reveal=1` superuser-only), env fallback merged at run
  time (DB wins, then env). Editor global-variable picker (§5.5).
- Auth: superuser bootstrap from `CRYSFLOW_SUPERUSER` /
  `CRYSFLOW_SUPERUSER_PASSWORD` env on first boot; login/logout with
  cookie sessions (`kemal-session`); password hashing via a vetted shard
  (argon2 via `crypto` bindings or bcrypt shard — pick at implementation,
  document in ADR-0004). `auth` off by default for local mode
  (`CRYSFLOW_AUTH=off`).
- API keys: create/revoke UI + routes (`/api/v1/api-keys`), per-flow and
  global scopes, hashed at rest, `x-api-key` checked on run/webhook/embed
  endpoints.
- Settings pages (frontend): Global Variables, API Keys, Shortcuts,
  Account.
- P2 (documented, skeleton only): organisations/workspaces with roles,
  flow sharing between users; OIDC login (provider config via env).

Specs: variable CRUD + masking + reveal gating; login/logout round-trip;
api-key auth accepts/rejects; env fallback precedence.

---

## §11 — Monitoring, tracing & evaluation

- Run records: every executor run writes a `runs` row (flow, session,
  status, inputs/outputs, duration, token totals, error) and `vertex_logs`
  rows per vertex (inputs/outputs JSON, duration, error) — wired through
  the §2.4 event stream, no executor changes needed beyond a sink adapter.
- Monitor view (frontend): runs table with filters (flow, status, period),
  run detail with vertex timeline (span tree from `RunnableEvent` via the
  callbacks bridge), token/cost totals per run/vertex.
- Exporters: OpenTelemetry spans (OTLP/HTTP) and a LangSmith-shaped JSON
  export endpoint (`GET /api/v1/runs/{id}/export?format=langsmith`).
- Cost accounting: provider usage → cost table per model slug
  (configurable rates; OpenRouter rows carry provider-reported cost via
  the lib usage extension — `[lib]` small addition).
- Evaluations (P2): datasets attached to flows, metric runners
  (exact-match, contains, LLM-judge via components), results table.
- Failure alerts: webhook on `run_failed` (flow-level config).

Specs: run rows written for success/failure/cancel; monitor queries;
exporter payloads.

---

## §12 — AI assistance inside CrysFlow

- Embedded assistant: a built-in flow (`templates/assistant.flow.json`)
  using an Agent component; the editor's Assistant panel chats with it
  over the Playground SSE and receives *flow patches* (JSON) it can apply.
- Component generation: "Generate component" dialog — prompt → custom
  component source drafted by the assistant flow → validated by compiling
  (spike pipelines §9) → saved as a custom component with generated specs.
- Both are dogfooded on the run API; no special server code beyond the
  template and the panel.

Specs: assistant template loads and the patch endpoint validates patches.

---

## §13 — Deployment & distribution

- Dockerfile (multi-stage): Bun builds the frontend, Crystal builds the
  server with embedded assets (`shards build --release` +
  `crystal build --release -Dembed_frontend` compile-time flag emitting
  assets into the binary via `crystal embed`).
- `docker-compose.yml` (SQLite profile, volume) + the existing
  `docker-compose.postgres.yml` profile; `.env.example` documents every
  `CRYSFLOW_*` variable.
- Kubernetes: `k8s/` manifests (Deployment, Service, PVC, Ingress template)
  + Helm chart stub.
- Hardening guide `docs/deployment-hardening.md`: auth on, custom
  components off, reverse-proxy TLS, secret rotation.
- Desktop: Tauri shell (`desktop/`) spawning the binary on a free port.
- Release pipeline: GitHub Actions matrix (linux x86_64/aarch64, macOS
  arm64, Windows x86_64) producing checksummed archives + changelog from
  conventional commits.

---

## §14 — Testing, documentation, examples

- Specs: per-section suites as listed; E2E (Playwright, gated):
  build Simple Agent in the editor → Playground run → API run → export →
  re-import → run again, all headless.
- Interop specs: Crystal MCP client (`langchain.cr`) against the CrysFlow
  MCP server (§8) and vice versa (CrysFlow MCP Tools component against a
  stub MCP server).
- Docs site (`docs/`): concepts mirroring Langflow's structure (editor,
  components, Playground, API, MCP, custom components, deployment),
  standalone Markdown rendered by the release pipeline; component
  reference generated from `Registry` (`crystal docs` for Crystal API +
  a generated `components.md` table).
- Templates gallery content (§7) equals Langflow starters.
- Compatibility matrix page: Langflow feature → CrysFlow status →
  `langchain.cr` capability, generated from this plan's checkboxes.

---

## Commit order (summary)

1. §3 registry model + DSL + routes + specs
2. §3.4/§3.5 Base dispatch, versioning, grouping model
3. §4a IO/prompt/parser components (+ lib Gemini/Azure)
4. §4a LLM/embeddings components (+ lib providers)
5. §4b splitters/loaders/vector stores (+ lib Qdrant/PGVector/Chroma)
6. §4b memory/tools/agents/utilities (+ lib SQL tools, vector memory)
7. §7 DB-backed flows CRUD + folders + templates + import/export (+ Langflow importer)
8. §8 run surfaces (api keys, webhook, snippets, files, MCP server, embed, A2A stub)
9. §9a bundles, code view, fork
10. §9b ADR-0001 spikes (wasm + native helper) → ABI v1
11. §9c compiler/loader pipelines + security switch + package API
12. §10 global variables + auth + api keys + settings pages (backend)
13. §11 run/vertex logging + monitor backend + exporters
14. §5 frontend scaffold + canvas/sidebar/nodes/inspector
15. §5 editor extras (notes, shortcuts, undo, lock, templates) + §6 Playground
16. §12 assistant template + panel
17. §13 Docker/compose/k8s/hardening/release pipeline
18. §14 E2E, docs site, generated component reference, compat matrix
19. Code-review pass over the whole diff vs this plan; fix everything found;
    final `crystal spec` + format + build; TODO updated to 0 open boxes
    (or explicit P2 leftovers).



