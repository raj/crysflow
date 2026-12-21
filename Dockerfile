# CrysFlow — single-binary image:
# stage 1 builds the frontend with Bun, stage 2 builds the Crystal server.
FROM oven/bun:1 AS frontend
WORKDIR /app/frontend
COPY frontend/package.json frontend/bun.lock* ./
RUN bun install --frozen-lockfile || bun install
COPY frontend/ ./
RUN bun run build

FROM crystallang/crystal:1.18.2 AS backend
WORKDIR /app
# langchain.cr is a sibling checkout in dev; for the image it is fetched
# from GitHub at the pinned tag (keep in sync with shard.yml releases).
ARG LANGCHAIN_REF=main
RUN git clone --depth 1 --branch "$LANGCHAIN_REF" https://github.com/raj/langchain.cr /langchain.cr
# Linking the sqlite3 shard needs the development header (libsqlite3.so),
# which the crystal base image does not ship.
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-dev \
    && rm -rf /var/lib/apt/lists/*
COPY shard.yml ./
COPY src/ ./src/
COPY examples/ ./examples/
COPY schemas/ ./schemas/
RUN sed -i "s|path: ../langchain.cr|path: /langchain.cr|" shard.yml && shards install
RUN crystal build --release src/main.cr -o /crysflow

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 libpq5 poppler-utils nodejs \
    && rm -rf /var/lib/apt/lists/*
COPY --from=backend /crysflow /usr/local/bin/crysflow
COPY --from=frontend /app/frontend/dist /app/frontend/dist
WORKDIR /app
EXPOSE 3000
ENV CRYSFLOW_DATABASE_URL=/data/crysflow.db \
    CRYSFLOW_FILES_DIR=/data/files
VOLUME ["/data"]
ENTRYPOINT ["/usr/local/bin/crysflow"]
