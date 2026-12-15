# ADR-0003: Remaining architecture decisions — execution model, component registry, secrets, code-execution sandbox

Status: **accepted**
Date: 2026-12-15

## Context

ADR-0002 settled the stack (Kemal, Bun tooling, SQLite/PostgreSQL) and
ADR-0001 the custom-component model. The remaining open decisions from
TODO §0 (plus three scoped choices in §4) are recorded here so
implementation can start without revisiting them.

## Decisions

### 1. Execution model: in-process fiber interpreter

Runs execute **in-process** as a topological graph interpreter over
fibers: per-vertex streaming events, cancellation and per-vertex
timeouts, concurrent runs of the same flow without shared mutable state.

- **Cycles are rejected** by graph validation; iteration is expressed
  with the Loop component, matching Langflow's model.
- External processes are used *only* where ADR-0001 already mandates
  them (custom IO components, code execution) — never for wiring
  built-in components together.

Rationale: `langchain.cr` streaming (`chain.stream`,
`agent.run_stream`, callbacks/tracer) is fiber/channel-native; an
external-process-per-flow design would re-implement all of it over IPC
for no benefit.

### 2. Component registry: macro DSL in CrysFlow

Crystal classes become node definitions through a **macro DSL declared
in CrysFlow** (name, category, ports with types, parameters), reusing
the metadata `langchain.cr` already generates (`WithJsonSchema`,
`TypedTool` schemas) instead of hand-written per-component JSON.

The registry emits exactly the `data.node.template` / `outputs`
structure of `schemas/flow-v1.schema.json`, so the saved flow JSON and
the editor are both generated from one source of truth.

### 3. Secrets: encrypted at rest, env-only mode allowed

API keys and global variables are stored **encrypted at rest**
(AES-GCM; master key from the `CRYSFLOW_SECRET_KEY` environment
variable). An env-only deployment mode (no secrets in the DB at all) is
supported. Secret fields in flows reference variables by name
(`global_variable`), never literal values (see flow schema v1).

Key rotation (re-encryption job) is deferred to P2; losing the master
key makes stored secrets unrecoverable by design.

### 4. Code-execution tools: native helper, off by default

The Python-REPL equivalent compiles the snippet on demand and runs it
as a **native helper process** (the ADR-0001 IO pipeline) with resource
limits. No arbitrary shell access. **Disabled by default** on public
servers, behind the same security switch as custom components (§9).

### 5. Scoped choices recorded from TODO §4

- **Data/Table representation**: `Data` is a free-form JSON object
  (Langflow-style `data.data` dict); components may declare optional
  typed columns on top. No strict DataFrame type in the component ABI.
- **PDF extraction** (`[lib]`): subprocess-adapter interface first
  (`pdftotext`/`mutool` when available, explicit error otherwise);
  pure-Crystal extraction only if the adapter proves insufficient.
- **Vector-store order** (`[lib]`): **Qdrant first** (raw HTTP, no
  native client needed), then PGVector, then Chroma; the remaining
  stores (Milvus/Pinecone/Weaviate/Elasticsearch/FAISS-class) stay P2.

### 6. Flow-format versioning policy

The v1 format (`schemas/flow-v1.schema.json`) freezes as **1.0** once
the §2 engine graph types land. Within a major version, changes are
**additive only** (new optional fields); between majors, a migrator
chain upgrades old exports on import. Semantic graph validation
(§2) is engine-side and intentionally outside JSON Schema.

## Consequences

- The §0 decision list is fully resolved except the two validation
  spikes (wasm + native helper) that pin the custom-component ABI v1 —
  they gate implementation, not direction.
- Multi-process execution, shell-based code tools, pure-Crystal PDF
  parsing and DB-encrypted secrets without a master key are explicitly
  out of scope until revisited by a later ADR.

## Alternatives rejected

- **Process-per-flow execution**: loses native streaming, adds IPC and
  lifecycle complexity, duplicates the ADR-0001 helper machinery.
- **Manual registry JSON per component**: drifts from the Crystal
  classes it describes; the macro DSL generates both from one source.
- **Plaintext or env-only secrets as the only modes**: plaintext leaks
  keys through exports/backups; env-only cannot serve the global-
  variables UI Langflow users expect.
- **In-process `eval`-style code execution**: Crystal cannot eval;
  a shell tool would be a security hole, hence helper processes.
