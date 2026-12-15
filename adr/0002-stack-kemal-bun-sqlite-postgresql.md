# ADR-0002: Stack — Kemal backend, Bun frontend tooling, SQLite by default / PostgreSQL in Docker

Status: **accepted**
Date: 2026-12-15

## Context

CrysFlow needs a Crystal HTTP API + execution engine serving a React Flow
editor, with a persistence story that is zero-config for a first run
(`crysflow` binary, one command) yet production-shaped for shared
deployments. Node.js is explicitly not wanted in the development
toolchain.

## Decision

- **Backend: Kemal** (Crystal web framework) on the native
  `HTTP::Server`, over a Crystal-native execution engine (fibers).
- **Frontend tooling: Bun** — package manager, script runner and test
  runner; Vite (dev server/bundler) is launched under the Bun runtime
  (`bun --bun`). No Node.js requirement in dev or CI (`oven-sh/setup-bun`).
  A plugin that absolutely needs Node is the only documented exception.
- **Persistence: SQLite by default** (single file next to the binary,
  zero-config first run), **PostgreSQL via the Docker Compose profile**
  for shared/production deployments. One logical schema
  (see `schemas/README.md`), migrations generated per dialect.
- **Distribution:** one static Crystal binary serving the API and the
  embedded frontend assets; Docker image built with Bun for the frontend
  stage and Crystal for the server stage.

## Consequences

- Local dev is two toolchains: Crystal (backend) + Bun (frontend).
  `docker compose up` brings up PostgreSQL for anyone who wants the
  production-shaped setup without installing it.
- SQLite and PostgreSQL dialects must be kept in lockstep (uuid/json/bool/
  timestamptz mappings documented in `schemas/README.md`); ORM-less
  `crystal-sqlite3` / `pg` shards with hand-written SQL per dialect are
  acceptable and keep the binary small.
- The frontend build must stay Bun-compatible: avoid Vite plugins that
  hard-require Node internals; verify in CI by building with Bun only.
