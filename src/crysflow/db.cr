require "db"
require "sqlite3"
require "pg"

module Crysflow
  # Database access (IMPLEMENTATION_1_2.md §1.5): one logical schema,
  # generated per dialect (SQLite by default, PostgreSQL in Docker).
  # This step creates tables only — repositories land with their features.
  module DB
    # Rewrites `?` placeholders to PostgreSQL's `$n` form, skipping string
    # and quoted-identifier literals. The code base writes dialect-neutral
    # SQL with `?` (SQLite's native form); crystal-pg sends the command
    # verbatim, where a bare `?` is a syntax error. Placeholders already in
    # `$n` form are left alone.
    def self.postgres_placeholders(sql : String) : String
      return sql unless sql.includes?('?')

      out = IO::Memory.new(sql.bytesize + 8)
      bytes = sql.to_slice
      quote = '\0'
      index = 0
      i = 0
      while i < bytes.size
        char = bytes[i].chr
        if quote != '\0'
          out.write_byte bytes[i]
          if char == quote
            if i + 1 < bytes.size && bytes[i + 1].chr == quote # doubled: escaped
              out.write_byte bytes[i + 1]
              i += 1
            else
              quote = '\0'
            end
          end
        elsif char == '\'' || char == '"'
          quote = char
          out.write_byte bytes[i]
        elsif char == '?'
          index += 1
          out << '$' << index
        else
          out.write_byte bytes[i]
        end
        i += 1
      end
      out.to_s
    end

    def self.connect(config : Config) : ::DB::Database
      connect(config.store, config.database_url)
    end

    def self.connect(store : Config::Store, database_url : String) : ::DB::Database
      case store
      when .postgres?
        ::DB.open(database_url)
      else
        url = if database_url == ":memory:"
                # Single-connection pool: every extra pooled connection would
                # open its own empty in-memory database.
                "sqlite3::memory:?initial_pool_size=1&max_pool_size=1"
              elsif database_url.starts_with?("sqlite3://") || database_url.starts_with?("sqlite3:")
                database_url
              else
                "sqlite3://#{database_url}"
              end
        ::DB.open(url)
      end
    end

    # Dialect type mapping (schemas/README.md).
    def self.uuid_type(store : Config::Store) : String
      store.postgres? ? "UUID" : "TEXT"
    end

    def self.json_type(store : Config::Store) : String
      store.postgres? ? "JSONB" : "TEXT"
    end

    def self.bool_type(store : Config::Store) : String
      store.postgres? ? "BOOLEAN" : "INTEGER"
    end

    def self.ts_type(store : Config::Store) : String
      store.postgres? ? "TIMESTAMPTZ" : "TEXT"
    end

    def self.float_type(store : Config::Store) : String
      store.postgres? ? "DOUBLE PRECISION" : "REAL"
    end

    record Migration, version : String, name : String, statements : Array(String)

    def self.migrations(store : Config::Store) : Array(Migration)
      uuid = uuid_type(store)
      json = json_type(store)
      bool = bool_type(store)
      ts = ts_type(store)
      real = float_type(store)

      [
        Migration.new("0001", "initial_schema", [
          <<-SQL,
          CREATE TABLE IF NOT EXISTS users (
            id #{uuid} PRIMARY KEY,
            username TEXT NOT NULL UNIQUE,
            password_hash TEXT NOT NULL,
            is_superuser #{bool} NOT NULL,
            created_at #{ts} NOT NULL,
            updated_at #{ts} NOT NULL
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS folders (
            id #{uuid} PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT,
            owner_id #{uuid} REFERENCES users(id),
            created_at #{ts} NOT NULL,
            updated_at #{ts} NOT NULL
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS flows (
            id #{uuid} PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT,
            tags #{json},
            data #{json} NOT NULL,
            version INTEGER NOT NULL,
            is_component #{bool} NOT NULL,
            locked #{bool} NOT NULL,
            mcp_enabled #{bool} NOT NULL,
            webhook #{bool} NOT NULL,
            a2a_enabled #{bool} NOT NULL,
            flow_type TEXT NOT NULL,
            endpoint_name TEXT UNIQUE,
            icon TEXT,
            icon_bg_color TEXT,
            folder_id #{uuid} REFERENCES folders(id),
            owner_id #{uuid} REFERENCES users(id),
            created_at #{ts} NOT NULL,
            updated_at #{ts} NOT NULL
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS flow_versions (
            id #{uuid} PRIMARY KEY,
            flow_id #{uuid} NOT NULL REFERENCES flows(id),
            data #{json} NOT NULL,
            version INTEGER NOT NULL,
            created_at #{ts} NOT NULL,
            UNIQUE (flow_id, version)
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS api_keys (
            id #{uuid} PRIMARY KEY,
            name TEXT NOT NULL,
            key_hash TEXT NOT NULL,
            flow_id #{uuid} REFERENCES flows(id),
            user_id #{uuid} REFERENCES users(id),
            created_at #{ts} NOT NULL,
            last_used_at #{ts}
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS global_variables (
            id #{uuid} PRIMARY KEY,
            name TEXT NOT NULL UNIQUE,
            value TEXT,
            is_secret #{bool} NOT NULL,
            created_at #{ts} NOT NULL,
            updated_at #{ts} NOT NULL
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS runs (
            id #{uuid} PRIMARY KEY,
            flow_id #{uuid} NOT NULL REFERENCES flows(id),
            session_id TEXT,
            status TEXT NOT NULL,
            inputs #{json},
            outputs #{json},
            error TEXT,
            tokens_in INTEGER,
            tokens_out INTEGER,
            cost #{real},
            started_at #{ts},
            finished_at #{ts}
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS vertex_logs (
            id #{uuid} PRIMARY KEY,
            run_id #{uuid} NOT NULL REFERENCES runs(id),
            vertex_id TEXT NOT NULL,
            component_type TEXT NOT NULL,
            inputs #{json},
            outputs #{json},
            duration_ms INTEGER,
            error TEXT,
            created_at #{ts} NOT NULL
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS files (
            id #{uuid} PRIMARY KEY,
            flow_id #{uuid} REFERENCES flows(id),
            path TEXT NOT NULL,
            mime_type TEXT,
            size BIGINT,
            created_at #{ts} NOT NULL
          )
          SQL
          <<-SQL,
          CREATE TABLE IF NOT EXISTS chat_sessions (
            id #{uuid} PRIMARY KEY,
            flow_id #{uuid} NOT NULL REFERENCES flows(id),
            session_key TEXT NOT NULL,
            messages #{json},
            created_at #{ts} NOT NULL,
            updated_at #{ts} NOT NULL,
            UNIQUE (flow_id, session_key)
          )
          SQL
        ]),
      ]
    end

    # Applies pending migrations in order, each in a transaction.
    # Idempotent: already-applied versions are skipped.
    def self.migrate!(db : ::DB::Database, store : Config::Store) : Nil
      db.exec <<-SQL
        CREATE TABLE IF NOT EXISTS schema_migrations (
          version TEXT PRIMARY KEY,
          applied_at TEXT NOT NULL
        )
        SQL

      applied = db.query_all("SELECT version FROM schema_migrations", as: String).to_set
      migrations(store).each do |migration|
        next if applied.includes?(migration.version)

        db.transaction do |tx|
          # Use the transaction's own connection: with a single-connection
          # pool (SQLite :memory:) going through `db` would deadlock.
          migration.statements.each { |statement| tx.connection.exec(statement) }
          tx.connection.exec(
            "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)",
            migration.version, Time.utc.to_rfc3339,
          )
        end
      end
    end
  end
end

# crystal-pg sends the command verbatim (no `?` → `$n` conversion): rewrite
# the placeholders when a PostgreSQL statement is built, so the dialect-neutral
# SQL written across the code base runs on both stores.
class PG::Statement
  def initialize(connection, command : String)
    super(connection, Crysflow::DB.postgres_placeholders(command))
  end
end
