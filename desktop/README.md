# Tiny Tauri shell: spawns the crysflow binary on a free localhost port
# and opens it in a native window. Build with `cargo tauri build` after
# placing the crysflow binary next to the app (see src-tauri/tauri.conf.json
# bundle resources) — or in dev mode it expects `crysflow` on PATH.
#
# Layout:
#   desktop/
#     package.json          (tauri CLI devDependency)
#     src-tauri/
#       Cargo.toml
#       tauri.conf.json     (window + bundle config, externalBin: crysflow)
#       src/main.rs         (spawn sidecar, wait for /health, open window)
#
# The Rust shell is intentionally minimal: find a free port, spawn the
# sidecar with CRYSFLOW_PORT=<port> and a temp CRYSFLOW_DATABASE_URL,
# poll /health, then navigate the window. On close, terminate the child.
