# Deployment hardening (public server)

CrysFlow defaults are tuned for local, single-user use. For a public
deployment, apply every item below.

## Minimum checklist

- [ ] Set a strong `CRYSFLOW_SECRET_KEY` (32 bytes, base64 or hex) and
      keep it only in the environment/secret manager — never in the repo.
- [ ] Set `CRYSFLOW_ALLOW_CUSTOM_COMPONENTS=false` and
      `CRYSFLOW_ALLOW_CODE_EXECUTION=false` (no user code execution).
- [ ] Create at least one API key before exposing run endpoints; rotate
      revoked keys (the old plaintext stops working immediately, but the
      *existence* of keys is what turns enforcement on).
- [ ] Put the server behind a TLS-terminating reverse proxy
      (Caddy/nginx/Traefik); set `X-Forwarded-Proto`/`X-Forwarded-Host`.
- [ ] Use the PostgreSQL profile (`docker-compose.postgres.yml`) with a
      managed backup of the `crysflow_pgdata` volume.
- [ ] Bound resources: `CRYSFLOW_MAX_VERTEX_CONCURRENCY`, per-run timeouts,
      and a max request body size at the proxy.
- [ ] Restrict the files directory (`CRYSFLOW_FILES_DIR`) to a dedicated,
      non-executable volume; loaders reject `..` traversal.
- [ ] Log shipping: JSON logs go to stdout (`CRYSFLOW_LOG_LEVEL=info`);
      ship them to your aggregator and alert on `run_failed` spikes.
- [ ] Keep the binary current: upgrade `langchain.cr` deliberately
      (path dependency in dev, pinned GitHub tag in the Docker build via
      `LANGCHAIN_REF`).

## Environment reference

| Variable | Default | Notes |
|---|---|---|
| `CRYSFLOW_HOST` | `0.0.0.0` | bind address |
| `CRYSFLOW_PORT` | `3000` | HTTP port |
| `CRYSFLOW_ENV` | `development` | `production` turns off exception pages |
| `CRYSFLOW_DATABASE_URL` | `./crysflow.db` | SQLite path or `postgres://…` URL |
| `CRYSFLOW_STORE` | inferred | `sqlite` \| `postgres` |
| `CRYSFLOW_SECRET_KEY` | — | 32-byte base64/hex master key |
| `CRYSFLOW_ALLOW_CUSTOM_COMPONENTS` | `true` | set `false` in public deployments |
| `CRYSFLOW_ALLOW_CODE_EXECUTION` | `false` | code-execution tools |
| `CRYSFLOW_MAX_VERTEX_CONCURRENCY` | `8` | executor bound |
| `CRYSFLOW_LOG_LEVEL` | `info` | `debug\|info\|warn\|error` |
| `CRYSFLOW_FILES_DIR` | `$TMPDIR/crysflow-files` | uploaded/loaded files |
| `CRYSFLOW_FRONTEND_DIR` | `frontend/dist` | built editor assets |
| `WASI_SDK_PATH` | — | needed to compile wasm custom components |
