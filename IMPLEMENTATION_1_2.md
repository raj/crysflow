# Implementation plan — §1 Foundations & §2 Flow engine

This plan turns TODO §1 (server skeleton, config, OpenAPI) and §2 (flow
model & execution engine) into ordered, verifiable steps. Each step lists
what to build, the concrete contract (types / endpoints / events), and the
specs that prove it is done. Decisions settled in ADR-0001 (hybrid custom
components), ADR-0002 (Kemal, Bun, SQLite/PostgreSQL) and ADR-0003 (fiber
interpreter, macro-DSL registry, encrypted secrets, helper-process code
execution) are taken as given.

Versions verified at writing time: Kemal 1.15 (Crystal >= 1.12),
crystal-sqlite3 0.24, crystal-pg 0.32, local Crystal 1.18.2.

## Target layout when both sections are done

```
crysflow/
├── shard.yml                      # kemal 1.15, sqlite3 0.24, pg 0.32, langchain (path)
├── docker-compose.postgres.yml    # PostgreSQL profile (ADR-0002)
├── src/crysflow.cr                # requires everything, exposes Crysflow::VERSION
├── src/crysflow/
│   ├── config.cr                  # §1.2  env-backed configuration
│   ├── errors.cr                  # §1.3  typed API errors + JSON error body
│   ├── logging.cr                 # §1.4  structured JSON logging
│   ├── db.cr + db/                # §1.5  connection, migrations (SQLite + PostgreSQL)
│   ├── server.cr + routes/        # §1.6-1.7 Kemal app, /health, /api/v1/version
│   ├── openapi.cr                 # §1.8  generated OpenAPI document
│   ├── flow/                      # §2.1-2.2 graph model + (de)serialization
│   │   ├── types.cr               #   Flow, Node, Edge, Port, PortType, FieldValue
│   │   ├── validation.cr          #   structural + semantic validation
│   │   └── json.cr                #   Langflow-compatible read/write
│   └── engine/                    # §2.3-2.10
│       ├── context.cr             #   RunContext, variables, session, cancellation
│       ├── events.cr              #   RunEvent + JSON encoding
│       ├── executor.cr            #   topological scheduler over fibers
│       ├── vertex.cr              #   one node execution, streaming relay
│       ├── freeze.cr              #   frozen outputs cache
│       └── tweaks.cr              #   per-run parameter overrides
├── spec/
│   ├── support/                   # app() helper, JSON request helpers
│   ├── config_spec.cr, errors_spec.cr, logging_spec.cr, db_spec.cr
│   ├── routes/health_spec.cr, openapi_spec.cr
│   └── flow/                      # types_spec, validation_spec, json_spec
└── docs/                          # generated API doc lives in .gitignore'd docs/
```

Each numbered step below is one commit; run `crystal spec` and
`crystal tool format --check src spec` at the end of every one.

---

## §1 — Foundations

### 1.1 Dependencies and layout

**shard.yml**

```yaml
name: crysflow
version: 0.1.0

description: |
  Visual flow builder for langchain.cr.
  Design, run and share LLM pipelines built with the Crystal LangChain shard from a graphical canvas.

authors:
  - raj deenoo <raj.deenoo@top-webgroup.com>

crystal: ">= 1.18.0"

license: MIT

dependencies:
  langchain:
    path: ../langchain.cr        # dev: path dependency; releases pin a github tag
  kemal:
    github: kemalcr/kemal
    version: 1.15.0
  sqlite3:
    github: crystal-lang/crystal-sqlite3
    version: 0.24.0
  pg:
    github: will/crystal-pg
    version: 0.32.0
```

**src/crysflow.cr**

```crystal
# CrysFlow — visual flow builder for langchain.cr.
#
# LangFlow, crystallized: design, run and share LLM pipelines built with
# the Crystal LangChain shard from a graphical canvas.
require "json"
require "kemal"
require "sqlite3"
require "pg"
require "langchain"
require "./crysflow/version"
require "./crysflow/config"
require "./crysflow/errors"
require "./crysflow/logging"
require "./crysflow/db"
require "./crysflow/server"
```

Requires are added step by step; the tree must compile after every step.

### 1.2 Configuration

`src/crysflow/config.cr` — env-backed, loaded once at boot, rebuildable in tests.

Contract:

- `Crysflow::Config` with: `host : String`, `port : Int32`,
  `env : String` (`development` | `production` | `test`), `store` (`sqlite` | `postgres`),
  `database_url : String` (SQLite file path or PostgreSQL URL), `secret_key : String`
  (AES-GCM master key, ADR-0003), `allow_custom_components : Bool`,
  `allow_code_execution : Bool`.
- `Config.from_env : Config` reads `CRYSFLOW_HOST` (default `0.0.0.0`),
  `CRYSFLOW_PORT` (`3000`), `CRYSFLOW_ENV` (`development`),
  `CRYSFLOW_DATABASE_URL` (`./crysflow.db`), `CRYSFLOW_STORE` (inferred from the
  URL scheme when absent: `postgres://` → Postgres, else SQLite),
  `CRYSFLOW_SECRET_KEY`, `CRYSFLOW_ALLOW_CUSTOM_COMPONENTS` (`true`),
  `CRYSFLOW_ALLOW_CODE_EXECUTION` (`false`).
- `.env` at the repo root is read in `development` only (same minimal reader as
  `langchain.cr` example 09: real environment wins, no dependency added).
- `CRYSFLOW_SECRET_KEY` must decode (base64 or hex) to exactly 32 bytes, else
  `Config::Error` at boot with an actionable message. Empty is allowed only when
  `env == "test"` (specs pass an explicit key).

Specs (`spec/config_spec.cr`): defaults; each env var override; store inference;
invalid port → `Config::Error`; bad secret key length → `Config::Error`; `.env`
parsing (quotes, comments, environment precedence).

### 1.3 Typed errors

`src/crysflow/errors.cr`

```crystal
module Crysflow
  # Base of all errors that map to a typed JSON error body.
  class Error < Exception
    getter status : Int32

    def initialize(@status : Int32, message : String)
      super(message)
    end
  end

  class BadRequestError < Error; end      # 400
  class NotFoundError < Error; end        # 404
  class ValidationError < Error; end      # 422 — graph/flow validation
  class ConflictError < Error; end        # 409
  class UpstreamError < Error; end        # 502 — provider/tool failure
  class UnauthorizedError < Error; end    # 401
  class ForbiddenError < Error; end       # 403
end
```

Error body (one shape everywhere):

```json
{ "error": { "type": "validation_error", "message": "...", "details": {} } }
```

`Error#to_json_object` builds it; `type` is the underscored class name
without the `Error` suffix. `details` carries structured context
(the list of graph issues for `ValidationError`, the provider status for `UpstreamError`).

Specs: status mapping for every subclass; JSON body shape; `details` round-trip.

### 1.4 Structured logging

`src/crysflow/logging.cr`

- `Crysflow::Log` facade over Crystal's `Log` with JSON formatter:
  one line per event: `{"ts":..., "level":..., "msg":..., "service":"crysflow", ...fields}`.
- `CRYSFLOW_LOG_LEVEL` (`debug|info|warn|error`, default `info`), forced `debug`
  in `development`, JSON in non-development, human-readable in development.
- Request logging as a Kemal `before_all` + `after_all` pair: method, path,
  status, duration_ms, request_id (generated, echoed in the `X-Request-Id` header).

Specs: level parsing; JSON shape (parse the emitted line back); request id header.

### 1.5 Database connection and migrations

`src/crysflow/db.cr` + `src/crysflow/db/migrations.cr`

- `Crysflow::DB.connect(config) : DB::Database` selecting the driver by `config.store`.
- `Crysflow::DB.migrate!(db)` — hand-written SQL per dialect, tracked in a
  `schema_migrations(version TEXT PRIMARY KEY, applied_at)` table. Initial set
  (logical schema from `schemas/README.md`): `flows`, `folders`, `flow_versions`,
  `users`, `api_keys`, `global_variables`, `runs`, `vertex_logs`, `files`,
  `chat_sessions`. This step creates tables only — no repositories yet.
- Dialect mapping in one helper module (`Crysflow::DB::Dialect`): uuid → `uuid`/`TEXT`,
  json → `jsonb`/`TEXT`, bool → native/`INTEGER`, timestamps → `timestamptz`/ISO-8601 `TEXT`.
- Tests run against SQLite in-memory by default; set `CRYSFLOW_TEST_DATABASE_URL`
  to a PostgreSQL URL to run the same specs on Postgres (Docker profile).

`docker-compose.postgres.yml`

```yaml
services:
  db:
    image: postgres:17
    environment:
      POSTGRES_USER: crysflow
      POSTGRES_PASSWORD: crysflow
      POSTGRES_DB: crysflow
    ports:
      - "5432:5432"
    volumes:
      - crysflow_pgdata:/var/lib/postgresql/data
volumes:
  crysflow_pgdata:
```

Specs (`spec/db_spec.cr`): migrations idempotent (run twice); every table
exists; `schema_migrations` rows; dialect helper outputs per store; same
suite green on Postgres when the env var is set.

### 1.6 Server skeleton

`src/crysflow/server.cr` + `src/crysflow/routes/*.cr`

- `Crysflow::Server.build(config) : Kemal::Config` style bootstrap that wires
  logging, JSON error handlers and routes, then `Kemal.run(host, port)`.
- `error 500/404/405` handlers returning the §1.3 JSON error body (Kemal note:
  `InitHandler` presets `text/html`, so the handler sets the content type).
- `Kemal.config.show_exceptions = false` outside development.

Specs (`spec/support/app.cr` + `spec/routes/health_spec.cr`) use Kemal's
`call_request_on_app`.

### 1.7 Health and version endpoints

- `GET /health` → `200 {"status":"ok","db":"ok","version":"0.1.0"}`; `503` with
  `{"status":"degraded","db":"error"}` when the `SELECT 1` check fails.
- `GET /api/v1/version` → `{"name":"crysflow","version":"0.1.0","crystal":..., "langchain": LangChain::VERSION?}`.

Specs: both endpoints happy path; `/health` with a closed DB → 503.

### 1.8 OpenAPI document

`src/crysflow/openapi.cr`

- Hand-maintained OpenAPI 3.1 document as a Crystal module returning JSON:
  `Crysflow::OpenAPI.document : JSON::Any`, served at `GET /api/v1/openapi.json`
  and referenced by `/api/v1/openapi.yaml` (same object, YAML serializer optional).
- One entry per route, added in the same commit as the route (rule from now on).
- Also exposes the flow schema: `GET /api/v1/schemas/flow` serves `schemas/flow-v1.schema.json`.

Specs (`spec/routes/openapi_spec.cr`): document parses; every registered route
path appears in `paths`; `openapi: "3.1.0"`; flow schema endpoint returns the
committed file byte-for-byte.

### 1.9 CI

`.github/workflows/ci.yml`: Crystal 1.18 — `shards install`, `crystal tool format
--check`, `crystal spec` (SQLite), build of `src/crysflow.cr`. A `postgres` job
runs `crystal spec` with `CRYSFLOW_TEST_DATABASE_URL` against a `postgres:17`
service container. Frontend/Bun jobs are added with the editor (§5).

---

## §2 — Flow model & execution engine

The engine consumes the Langflow-compatible JSON of
`schemas/flow-v1.schema.json`. Parsing keeps unknown fields (permissive
schema), so the model stores what it understands and passes the rest through
on write-back.

### 2.1 Graph types

`src/crysflow/flow/types.cr`

```crystal
module Crysflow::Flow
  # Port data types — the "colors" of the editor. `Other` = Langflow's
  # catch-all for handle fields (the accepted types are listed separately).
  enum PortType
    Message; LanguageModel; Tool; Memory; Embeddings; Data; Table; Json; Other
    def to_s : String
      case self
      in .message?       then "Message"
      in .language_model? then "LanguageModel"
      in .tool?          then "Tool"
      in .memory?        then "Memory"
      in .embeddings?    then "Embeddings"
      in .data?          then "Data"
      in .table?         then "Table"
      in .json?          then "JSON"
      in .other?         then "other"
      end
    end
  end

  # One template field of a component (parameter or handle input).
  struct Field
    getter name : String
    getter display_name : String
    getter type : String                       # "str", "int", "float", "bool", "other", "prompt", "secret", ...
    getter input_types : Array(String)?        # accepted data types (handle fields)
    getter value : JSON::Any?
    getter global_variable : String?           # secret sourced from a global variable
    getter required : Bool
    getter show : Bool
    getter advanced : Bool
    getter list : Bool
    getter options : Array(JSON::Any)?
    getter extra : JSON::Any                   # pass-through of unknown keys
  end

  # One output of a component: a port plus the Crystal method producing it.
  struct Output
    getter name : String
    getter display_name : String
    getter method : String
    getter types : Array(String)
    getter selected : String?
    getter group_outputs : Bool
  end

  struct Position
    getter x : Float64
    getter y : Float64
  end

  # A component instance on the canvas (Langflow `genericNode`).
  class Node
    getter id : String                         # "<ComponentName>-<suffix>"
    getter type : String                       # component class name
    getter display_name : String
    getter description : String
    getter icon : String
    getter position : Position
    getter fields : Hash(String, Field)        # keyed by field name, ordered (field_order)
    getter outputs : Array(Output)
    getter metadata : ComponentMetadata
    getter frozen : Bool
    getter tool_mode : Bool
    getter edited : Bool                       # custom/edited component (carries code)
    getter code : String?
    getter selected_output : String?
  end

  struct ComponentMetadata
    getter module : String                     # Crystal class path (built-ins)
    getter code_hash : String
    getter runtime : String                    # "builtin" | "wasm" | "native-helper"
  end

  # One end of an edge, as carried structured in `edge.data`.
  struct Handle
    getter id : String
    getter name : String                       # source: output name; target: field name
    getter types : Array(String)               # source: output_types; target: inputTypes
    getter kind : String                       # source: dataType; target: field type
  end

  struct Edge
    getter id : String
    getter source : String
    getter target : String
    getter source_handle : Handle
    getter target_handle : Handle
  end

  # A sticky note on the canvas.
  struct Note
    getter id : String
    getter position : Position
    getter markdown : String
  end

  struct Viewport
    getter x : Float64
    getter y : Float64
    getter zoom : Float64
  end

  # The whole graph (Langflow top-level `data`).
  class Graph
    getter nodes : Array(Node)
    getter edges : Array(Edge)
    getter notes : Array(Note)
    getter viewport : Viewport
    def node(id : String) : Node?
    def incoming(node_id : String) : Array(Edge)
    def outgoing(node_id : String) : Array(Edge)
  end

  # A flow document: metadata plus the graph.
  class Flow
    getter id : String?
    getter name : String
    getter description : String
    getter tags : Array(String)
    getter flow_type : String                  # "workflow" | "agent"
    getter crysflow_version : String
    getter folder_id : String?
    getter locked : Bool
    getter endpoint_name : String?
    getter mcp_enabled : Bool
    getter webhook : Bool
    getter a2a_enabled : Bool
    getter graph : Graph
  end
end
```

Rules: `Flow.from_json` never raises on unknown keys (stored in `extra` /
dropped silently); it raises `Crysflow::ValidationError` on the structural
problems the schema requires (missing `name`, `data.nodes`, node `id`/`type`).
`Flow#to_json` writes the Langflow shape back: top-level keys, `data.nodes`
(`genericNode` + `noteNode`), `data.edges` with structured `data` handles **and**
the React-Flow encoded strings (quotes replaced by `œ`), edge ids rebuilt as
`xy-edge__<source><enc>-<target><enc>`.

Specs (`spec/flow/types_spec.cr`): parse `examples/flows/simple-agent.flow.json`;
round-trip equality on the known shape (unknown extras preserved); the two
handle encodings stay consistent after a round-trip; `incoming`/`outgoing`.

### 2.2 Validation

`src/crysflow/flow/validation.cr` — `Flow::Validator.validate(flow, registry) : Array(Issue)`

```crystal
struct Issue
  enum Severity
    Error   # blocks the run
    Warning # run allowed, surfaced in the editor
  end
  getter severity : Severity
  getter code : String                         # "unknown_component", "cycle", ...
  getter message : String
  getter node_id : String?
  getter edge_id : String?
end
```

Checks (each one a private method, one spec group per check):

| Code | Severity | Rule |
|---|---|---|
| `unknown_component` | error | `node.type` not in the registry (or a disabled runtime, per config flags) |
| `dangling_edge` | error | edge `source`/`target` not in `nodes` |
| `unknown_port` | error | handle `name` is not an output of the source / a field of the target |
| `incompatible_types` | error | no overlap between source `output_types` and target `input_types` |
| `required_missing` | error | required field has no value and no incoming edge (unless `tool_mode`) |
| `cycle` | error | directed cycle (ADR-0003: loops go through the Loop component) |
| `multiple_inputs` | error | a non-list field receives more than one edge |
| `global_variable_missing` | warning | `global_variable` not defined at validation time (resolved again at run) |
| `no_entrypoint` | warning | no node produces a flow output / no run target |

Cycle detection: iterative DFS with colors (white/grey/black) over the
adjacency built from edges — no recursion, no allocation per visit beyond the
colour array. Messages are editor-friendly and carry `node_id`/`edge_id`.

Specs (`spec/flow/validation_spec.cr`): one fixture per code (valid and
invalid variant), a flow with several issues returns all of them, the
Simple Agent example validates clean against a stub registry.

---

### 2.3 Component contract (the engine's side of the registry)

The full macro-DSL registry is §3 work; §2 only needs the *contract* the
engine calls. `src/crysflow/engine/component.cr`:

```crystal
module Crysflow::Engine
  # What a component receives for one execution.
  struct Inputs
    getter fields : Hash(String, JSON::Any)     # resolved parameter values (after tweaks)
    getter edges : Hash(String, Array(PortValue)) # connected values keyed by field name
    getter context : RunContext
  end

  # Runtime objects flowing along edges (JSON projection kept alongside).
  alias RuntimeObject = LangChain::Core::Message |
                        LangChain::Core::BaseChatModel |
                        LangChain::Core::Tool |
                        LangChain::Memory::BaseChatHistory |
                        JSON::Any

  # A value flowing along an edge: its declared type plus the runtime object.
  struct PortValue
    getter type : String                        # PortType name
    getter value : RuntimeObject
    getter to_json_value : JSON::Any            # for logs, freeze cache and SSE
  end

  # Implemented by every built-in component (generated by the registry DSL later).
  abstract class Component
    abstract def definition : JSON::Any         # template + outputs snapshot, as saved in flows
    abstract def execute(inputs : Inputs, output : String, sink : Proc(JSON::Any, Nil)) : PortValue
  end
end
```

- `output` selects which `outputs[]` entry is requested (output-type selection).
- `sink` is the streaming relay: a component calls it with token deltas /
  tool-call events; non-streaming components never call it.
- Runtime objects flow typed (`PortValue.value` union); JSON projections are
  used for logs, the freeze cache and the event stream.

### 2.4 Run context and events

`src/crysflow/engine/context.cr`

```crystal
module Crysflow::Engine
  class RunContext
    getter run_id : String
    getter flow_id : String
    getter session_id : String?
    getter tweaks : Hash(String, JSON::Any)    # node_id => {field => value}
    getter variables : Hash(String, String)    # global variables resolved for this run
    getter cancelled : Bool
    getter deadline : Time::Instant?
    def cancel : Nil
    def remaining : Time::Span?
    def langchain_config : LangChain::Core::RunnableConfig   # timeout + callbacks bridge
  end
end
```

`src/crysflow/engine/events.cr` — the SSE contract, stable from day one:

```crystal
struct RunEvent
  enum Kind
    RunStarted; VertexStarted; Token; ToolCall; ToolResult
    VertexCompleted; RunCompleted; RunFailed; RunCancelled
  end
  getter kind : Kind
  getter run_id : String
  getter vertex_id : String?                   # absent on run-level events
  getter data : JSON::Any
  getter ts : Time
end
```

Wire format, one JSON object per SSE line (`data: {...}`):

| kind | data |
|---|---|
| `run_started` | `{"flow_id":..., "session_id":...}` |
| `vertex_started` | `{"component": type, "inputs": {...}}` |
| `token` | `{"delta": "..."}` |
| `tool_call` | `{"id":..., "name":..., "arguments": "..."}` |
| `tool_result` | `{"id":..., "content": "..."}` |
| `vertex_completed` | `{"output_type":..., "output": {...}, "duration_ms":..., "usage": {...}?}` |
| `run_completed` | `{"outputs": {...}, "duration_ms":...}` |
| `run_failed` | `{"error": {"type":..., "message":...}}` |
| `run_cancelled` | `{}` |

The mapping from `langchain.cr` is mechanical: `chain.stream` deltas → `token`,
`AgentStreamEvent` tool calls/results → `tool_call`/`tool_result`,
`RunnableEvent` (tracer) → vertex start/completion timings, provider `usage`
→ `vertex_completed.usage`.

Specs (`spec/engine/events_spec.cr`): every kind serializes to the documented
shape; unknown `data` keys are preserved.

### 2.5 Executor

`src/crysflow/engine/executor.cr`

- `Engine.execute(flow, registry, context, &sink : RunEvent ->) : RunResult`
  validates first (errors → `ValidationError` before any component runs),
  then runs the graph.
- **Scheduling** (ADR-0003): compute in-degree from edges; vertices with
  in-degree 0 start immediately, each in its own fiber; when a vertex finishes,
  decrement its successors and spawn those reaching 0. Same-depth vertices run
  concurrently, bounded by a semaphore (`CRYSFLOW_MAX_VERTEX_CONCURRENCY`,
  default 8) — a `Channel(Nil)` used as a counting semaphore, since Crystal
  has no built-in one.
- Vertices frozen (§2.7) are resolved from the cache without a fiber.
- **Fan-in**: a vertex waits for *all* its incoming edges. Each edge has a
  `Channel(PortValue)`(capacity 1); the vertex receives from each and groups
  by target field (`list: true` fields accumulate, others take the single value).
- **Cancellation**: every blocking wait is a `select` on the edge channel,
  a per-run cancellation channel (`context.cancel` closes it) and the optional
  deadline. On cancel or timeout, pending vertices fail fast with
  `run_cancelled` / `run_failed`, started vertices see `context.cancelled?`.
- **Errors**: a vertex exception marks the run failed immediately; the error
  is emitted as `run_failed` (typed, ADR-0003 §1.3 body), remaining vertices
  are not started. Events after failure are suppressed except the terminal one.
- `RunResult` = `{outputs : Hash(String, JSON::Any), events : Array(RunEvent)?,
  duration : Time::Span}` where `outputs` is keyed by the flow's terminal
  vertices (Chat Output / Text Output nodes), in graph order.

Specs (`spec/engine/executor_spec.cr`) with stub components from a test
registry: linear chain; diamond fan-out/fan-in with correct grouping; no
dependencies → concurrent start (observable ordering with sleeps); a vertex
error stops the run with one `run_failed`; cancellation mid-run; per-vertex
timeout; event ordering (`run_started` first, exactly one terminal event);
frozen vertices skipped.

### 2.6 Vertex execution

`src/crysflow/engine/vertex.cr`

- `VertexRunner.call(node, inputs, context, sink) : PortValue`:
  1. apply tweaks to the node's fields (§2.9),
  2. resolve `global_variable` references against `context.variables`
     (missing → `UpstreamError` naming the variable),
  3. instantiate the component (built-in: from the registry; custom: through
     the ADR-0001 pipelines — not wired in §2, stubbed behind the same contract),
  4. call `execute` with a wrapped sink that stamps `vertex_id` on events and
     enforces `context.cancelled?` between deltas (abort by raising internally,
     converted to cancellation),
  5. time the call, emit `vertex_started` / `vertex_completed`.

### 2.7 Freeze

`src/crysflow/engine/freeze.cr` — `FreezeCache` keyed by
`flow_id + vertex_id + inputs-hash + node-definition-hash`:

- a frozen vertex returns the cached `PortValue` (rehydrated from its JSON
  projection) and emits `vertex_completed` with `"frozen": true`;
- freezing a vertex freezes all its upstream vertices (editor semantics);
- the cache is invalidated when the definition hash or the inputs change;
- in-memory per flow in §2; persisted through `vertex_logs` later (§11).

Specs: frozen vertex not executed (counter component); upstream implicitly
frozen; changed input busts the cache.

### 2.8 Tweaks

`src/crysflow/engine/tweaks.cr` — `Tweaks.apply(node, raw : JSON::Any?)`:
Langflow-style per-run overrides keyed by node id (`{"ChatInput-xx": {"input_value": "hi"}}`),
nested dot-paths allowed for `template`-style payloads. Unknown node ids or
fields → `ValidationError` (typo protection); secret fields cannot be
tweaked to literal values when a `global_variable` is set (ignored + warning).

Specs: override applied; unknown node rejected; secret literal ignored.

### 2.9 Run API on top of the engine

`src/crysflow/routes/run.cr` (first real consumer of §2):

- `POST /api/v1/run/{flow_id}` — body `{"input_value"?: String, "session_id"?: String, "tweaks"?: {...}}`
  → runs the stored flow, returns the terminal outputs (non-streaming).
- `POST /api/v1/run/{flow_id}/stream` — same body, `text/event-stream` of §2.4.
- `POST /api/v1/validate` — body = a flow JSON → `{"valid": bool, "issues": [...]}`.

Specs (`spec/routes/run_spec.cr`): seeded Simple Agent flow with stub
components (no network): run → outputs; stream → event sequence; invalid
flow → 422 with issues; validation endpoint mirrors `Validator`.

### 2.10 Order of implementation

| Commit | Content | Proves |
|---|---|---|
| 1 | §1.1 dependencies + §1.2 config | config_spec |
| 2 | §1.3 errors + §1.4 logging | errors_spec, logging_spec |
| 3 | §1.5 db + migrations + compose | db_spec (SQLite; Postgres job) |
| 4 | §1.6 server + §1.7 health/version | routes specs |
| 5 | §1.8 OpenAPI + §1.9 CI | openapi_spec, CI green |
| 6 | §2.1 graph types + JSON round-trip | flow/types_spec |
| 7 | §2.2 validation | flow/validation_spec |
| 8 | §2.3 contract + §2.4 context/events (no execution yet) | engine/events_spec |
| 9 | §2.5 executor + §2.6 vertex with stub registry | engine/executor_spec |
| 10 | §2.7 freeze + §2.8 tweaks | freeze/tweaks specs |
| 11 | §2.9 run/validate routes | routes/run_spec |

Definition of done for the whole plan: all specs above green on SQLite and
PostgreSQL, `crystal tool format --check` clean, `examples/flows/simple-agent.flow.json`
loads, validates and executes end-to-end with stub components, and the
TODO §1/§2 boxes are ticked.

