<p align="center">
  <img src="frontend/public/logo.svg" alt="CrysFlow logo" width="112" height="112">
</p>

<h1 align="center">CrysFlow</h1>

<p align="center"><strong>LangFlow, crystallized.</strong></p>

<p align="center">
  Visual flow builder for <a href="https://github.com/raj/langchain.cr"><code>langchain.cr</code></a> — design, run and<br />
  share LLM pipelines built with the Crystal LangChain shard, from a graphical<br />
  canvas instead of code alone.
</p>

<img src="frontend/public/og-image.png" alt="CrysFlow — LangFlow, crystallized. Visual flow builder for langchain.cr: LCEL chains, agents, RAG, tools and MCP." width="100%" />

## Features

- **Visual editor** — React Flow canvas with drag & drop components, typed and
  color-coded ports, dynamic ports (a Prompt Template variable becomes an
  input), undo/redo, alignment, sticky notes, flow lock, single-vertex runs and
  concurrent-editing presence.
- **Execution engine** — topological runs over fibers, streaming events over SSE
  (tokens, tool calls/results, per-vertex timing and token usage), per-run
  *tweaks*, freeze/cache of vertices, cancellation, timeouts and concurrent
  runs of the same flow.
- **41 built-in components** — OpenAI, OpenAI-compatible (OpenRouter, DeepSeek,
  Groq, vLLM…), Anthropic and Ollama models; prompt templates and few-shot
  prompts; string/JSON/structured output parsers; tool-calling agents with
  memory; Calculator, API Request, File and MCP tools; URL/PDF/CSV/directory
  loaders; text splitters; embeddings and an in-memory vector store; flow
  utilities (Loop, Conditional Router, Merge, Delay…).
- **Playground** — streamed chat bound to Chat Input/Output, tool-call timeline,
  memory inspection, live tweaks, attachments and a shareable link per flow.
- **Run flows anywhere** — REST API (`POST /api/v1/run/{id}` and `/stream`),
  webhooks, an MCP server exposing flows as tools (plus `crysflow mcp-stdio`),
  MCP client tools for agents, an embeddable chat widget and API keys.
- **Assistant** — drafts a flow from a natural-language request with the
  configured chat model, validated before it lands on the canvas.
- **Operations** — SQLite by default or PostgreSQL, secrets encrypted at rest,
  user accounts and sessions, run monitor with token accounting, OpenAPI
  document (`/api/v1/openapi.json`), Docker image, Kubernetes manifests and
  Helm chart.

See [docs/concepts.md](docs/concepts.md) for the mental model and
[docs/compatibility-matrix.md](docs/compatibility-matrix.md) for LangFlow parity.

## Quick start

Requirements: [Crystal](https://crystal-lang.org) ≥ 1.18 with `shards`,
[Bun](https://bun.sh), and [`langchain.cr`](https://github.com/raj/langchain.cr)
checked out **next to** this repository (it is a path dependency in `shard.yml`).

```bash
git clone https://github.com/raj/langchain.cr ../langchain.cr   # sibling checkout
git clone https://github.com/raj/crysflow && cd crysflow
shards install

# frontend (served by the server from frontend/dist)
cd frontend && bun install && bun run build && cd ..

# server — CRYSFLOW_SECRET_KEY must decode to 32 bytes (base64 or hex)
export CRYSFLOW_SECRET_KEY=$(openssl rand -base64 32)
crystal build src/main.cr -o crysflow
./crysflow                      # http://localhost:3000
```

Open http://localhost:3000: the six starter flows (simple agent, chat with
memory, basic RAG, webhook agent, SQL agent, MCP client agent) are seeded on
first boot. Model API keys are **global variables** — set them in *Settings*
(e.g. `OPENROUTER_API_KEY`, referenced by the model components) or in the
environment; the literal key is never exported in a flow.

In development, `.env` at the repository root is read (real environment wins)
and authentication is not required. To bootstrap the first administrator, start
once with `CRYSFLOW_SUPERUSER` and `CRYSFLOW_SUPERUSER_PASSWORD` set.

### Docker

```bash
export CRYSFLOW_SECRET_KEY=$(openssl rand -base64 32)
docker compose up --build -d   # http://localhost:3000, data in a named volume
```

The image builds the frontend with Bun and the server with Crystal (fetching
`langchain.cr` from GitHub — override with `--build-arg LANGCHAIN_REF=<tag>`).
For PostgreSQL, start `docker-compose.postgres.yml` and point
`CRYSFLOW_DATABASE_URL` at `postgres://crysflow:crysflow@localhost:5432/crysflow`.

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `CRYSFLOW_SECRET_KEY` | — (required) | 32-byte key (base64/hex) encrypting secrets and signing sessions |
| `CRYSFLOW_HOST` / `CRYSFLOW_PORT` | `0.0.0.0` / `3000` | HTTP bind address |
| `CRYSFLOW_ENV` | `development` | `development`, `production` or `test` |
| `CRYSFLOW_DATABASE_URL` | `./crysflow.db` | SQLite path or `postgres://…` (store inferred from the scheme) |
| `CRYSFLOW_AUTH_REQUIRED` | `true` outside development | Require a session or `x-api-key` on the API |
| `CRYSFLOW_SUPERUSER` / `CRYSFLOW_SUPERUSER_PASSWORD` | — | Bootstrap the first superuser (only when no user exists) |
| `CRYSFLOW_ALLOW_CUSTOM_COMPONENTS` | `false` | Compile/run user components (explicit opt-in) |
| `CRYSFLOW_ALLOW_CODE_EXECUTION` | `false` | Code-execution tools |
| `CRYSFLOW_ALLOW_PRIVATE_URLS` | `false` | Let URL/API components reach private addresses (SSRF guard) |
| `CRYSFLOW_ASSISTANT_MODEL` | `nvidia/nemotron-3.5-super-vl:free` | OpenRouter model used by the Assistant |
| `CRYSFLOW_LOG_LEVEL` | `debug` in development | `debug`, `info`, `warn`, `error` |
| `CRYSFLOW_FRONTEND_DIR` | `frontend/dist` | Built frontend served by the binary |

Public-server checklist: [docs/deployment-hardening.md](docs/deployment-hardening.md).
Kubernetes manifests and a Helm chart live under [`k8s/`](k8s/).

## Development

```bash
shards install
crystal spec                                   # Postgres specs need CRYSFLOW_TEST_DATABASE_URL
crystal tool format src spec
crystal build src/main.cr -o crysflow

cd frontend
bun run dev                                    # Vite dev server
bun run typecheck && bun run build
```

- Flow JSON schema: [`schemas/flow-v1.schema.json`](schemas/flow-v1.schema.json)
  (Langflow-compatible export format) with rationale in
  [`schemas/README.md`](schemas/README.md); examples in
  [`examples/flows/`](examples/flows/).
- Custom components and packages: [docs/custom-packages.md](docs/custom-packages.md).
- Architecture decisions: [`adr/`](adr/). Roadmap and parity tracking:
  [TODO.md](TODO.md).

## License

MIT
