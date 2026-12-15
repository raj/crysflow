# ADR-0001: Hybrid custom-component model (WASM for pure code, native helpers for IO)

Status: **accepted**
Date: 2026-12-15

## Context

LangFlow lets users write custom Python components and hot-loads them.
Crystal has no equivalent: it is ahead-of-time compiled to native binaries,
and there is no `dlopen`-style loading of user Crystal code in a running
process. CrysFlow still needs user-authored components edited in the browser
and executed without rebuilding the whole server by hand.

Evidence gathered before deciding:

- **Crystal→WASM works for native-free code.** In `raj/flock`, `web/build.sh`
  compiles Flock's ECS core to `wasm32-wasi` through the `wesh` shard's
  patched crystal-js toolchain (WASI sysroot auto-fetched on first run,
  `wasm-ld` + `wasm-opt`, generated JS glue with linear-memory interop) and
  runs it in the browser (`JS.export`, `@[JS::Method]`). A stock
  `crystal build --target wasm32-unknown-wasi` fails to link in a vanilla
  environment (missing wasi sysroot) — the `wesh` toolchain is what makes it
  work, so CrysFlow reuses it rather than the stock target directly.
- **`raj/wgpu-cr` contains no WASM work** (native ELF vendor lib, native
  examples only) — it proves Crystal↔C-ABI interop, not guest execution.
- **The wasm guest has no IO.** Stdlib HTTP/sockets/threads/processes are
  unavailable inside a `wasm32-wasi` guest, and `langchain.cr` providers,
  MCP client, file/SQL tools all need exactly that. Pure computation
  (parsers, transforms, prompt logic, structured-output shaping) needs none
  of it and is the natural wasm citizen.
- **Compiling Crystal is slow** compared to importing Python: seconds per
  component. Any on-save compilation must be cached (by source hash) and its
  latency surfaced in the editor.

## Decision

Custom components use a **hybrid** model, chosen per component by its author
(the authoring guide documents how to declare it):

1. **Pure components → WASM.** The server compiles the user's Crystal source
   on save (source-hash cache) to `wasm32-wasi` via the `wesh`/crystal-js
   toolchain, and loads the module with wasmtime server-side (same module
   reusable for browser previews). Component ABI v1: JSON in/out; resource
   limits (time, fuel, memory) enforced by the runtime. The sandbox is a
   security feature for untrusted pure code.
2. **IO/LLM components → native helper processes.** The server compiles the
   source on save to a separate native binary speaking JSON-RPC over stdio
   (or local HTTP), supervised like any worker (timeouts, crash isolation,
   restart). Full `langchain.cr` access (providers, MCP, fibers).
3. **Built-ins stay compile-time.** Core components ship inside the CrysFlow
   binary through the component registry; no runtime compilation involved.

Both pipelines share the compile-on-save UX and cache; they differ only in
artifact and loader.

## Consequences

- Editors get a real hot-edit loop for custom components, at the cost of a
  visible compile step (cached by source hash; incremental rebuilds where
  the toolchain allows).
- Pure components gain sandboxing and portability (server or browser). IO
  components keep full capabilities but run unsandboxed as child processes —
  deployments that cannot trust component authors use the
  `ALLOW_CUSTOM_COMPONENTS=false`-equivalent switch (see TODO §9).
- A future host-imports ABI (guest calls `http_post` etc. provided by the
  host, as `flock/web` exposes JS to its guest) could move some IO
  components into wasm later without changing the authoring model; it is
  explicitly **not** in v1.
- Two validation spikes gate the implementation: a pure parser component
  compiled via `wesh` and loaded by wasmtime, and a native helper speaking
  JSON-RPC over stdio (compile latency + ABI shape).

## Alternatives rejected

- **Compile-time registration only** (`components/` folder scanned at
  CrysFlow build time): simplest and safest, but no in-browser authoring
  loop — rebuild-the-server UX, unlike LangFlow.
- **WASM for everything**: blocked by the IO limits above; would require
  reimplementing `langchain.cr` providers on host imports before any
  LLM component could run.
- **External processes only**: works for everything but gives up the wasm
  sandbox/portability win for the majority of components (pure transforms),
  which are also the most common custom-component case.
