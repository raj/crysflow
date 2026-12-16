require "json"
require "digest/sha256"
require "file_utils"
require "uuid"

module Crysflow
  # API keys and flow files (IMPLEMENTATION_3_14.md §8/§10 groundwork).
  # Keys are stored hashed (SHA-256 of the random token); the plaintext is
  # only ever shown once, at creation.
  module ApiKeys
    def self.generate : String
      "cfk_" + UUID.random.to_s.gsub("-", "") + UUID.random.to_s.gsub("-", "")[0, 8]
    end

    def self.hash_key(key : String) : String
      Digest::SHA256.hexdigest(key)
    end

    def self.create(db : ::DB::Database, name : String, flow_id : String? = nil) : Tuple(String, String)
      plain = generate
      id = UUID.random.to_s
      db.exec("INSERT INTO api_keys (id, name, key_hash, flow_id, user_id, created_at, last_used_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
        id, name, hash_key(plain), flow_id, nil, Time.utc.to_rfc3339, nil)
      {id, plain}
    end

    def self.valid_for?(db : ::DB::Database, key : String, flow_id : String) : Bool
      return false if key.empty?

      hashed = hash_key(key)
      row = db.query_one?("SELECT flow_id, 1 FROM api_keys WHERE key_hash = ?", hashed, as: {String?, Int32})
      return false unless row

      bound = row[0]
      bound.nil? || bound == flow_id
    end

    def self.list(db : ::DB::Database) : Array(Tuple(String, String, String?))
      db.query_all("SELECT id, name, flow_id FROM api_keys ORDER BY created_at DESC",
        as: {String, String, String?})
    end

    def self.revoke(db : ::DB::Database, id : String) : Bool
      db.exec("DELETE FROM api_keys WHERE id = ?", id).rows_affected > 0
    end

    def self.auth_required? : Bool
      Server.config.auth_required
    end

    # True when any key exists at all (enforcement is on even if this
    # caller has no key yet — fail closed rather than open).
    def self.any_keys?(db : ::DB::Database) : Bool
      db.query_one("SELECT COUNT(*) FROM api_keys", as: Int32) > 0
    end

    # Enforces `x-api-key`. When auth is required (any environment except
    # test/development without an explicit override) or when any key
    # exists, a valid key is mandatory. A key authorizes runs of its bound
    # flow (by stored id or name); unbound (global) keys authorize every
    # flow; a key bound to another flow never does.
    def self.authorize!(env : HTTP::Server::Context, flow_id : String, flow_name : String? = nil) : Nil
      db = Server.database
      required = auth_required? || any_keys?(db)
      return unless required

      # A signed-in user session satisfies the gate for any flow.
      if Crysflow::Auth.current_user(env)
        return
      end

      key = env.request.headers["x-api-key"]? || env.request.headers["X-Api-Key"]? || ""
      authorized = valid_for?(db, key, flow_id) ||
                   (flow_name ? valid_for?(db, key, flow_name) : false)
      unless authorized
        raise Crysflow::UnauthorizedError.new("invalid or missing API key")
      end
      nil
    end

    # Admin gate for key/variable management and other sensitive surfaces.
    # Only an unbound (global) key satisfies it; keys bound to a flow never
    # grant administration. Bootstrap rule: when the environment is not
    # test/development and no key exists yet, creation is refused —
    # provision the first key out-of-band (CLI/env) or run with
    # CRYSFLOW_ENV=development once. In test/dev the first key creation
    # stays open so specs and local setups work.
    def self.authorize_admin!(env : HTTP::Server::Context) : Nil
      db = Server.database
      if Server.config.env == "test"
        return unless auth_required? || any_keys?(db)
      elsif !any_keys?(db)
        raise Crysflow::ForbiddenError.new(
          "no API key provisioned yet: create the first key out-of-band " \
          "(run with CRYSFLOW_ENV=development once, or seed via CLI) before using admin surfaces")
      end

      if user = Crysflow::Auth.current_user(env)
        return if user.is_superuser

        raise Crysflow::ForbiddenError.new("superuser required")
      end

      key = env.request.headers["x-api-key"]? || env.request.headers["X-Api-Key"]? || ""
      unless valid_global?(db, key)
        raise Crysflow::UnauthorizedError.new("invalid or missing API key")
      end
      nil
    end

    def self.valid_global?(db : ::DB::Database, key : String) : Bool
      return false if key.empty?

      hashed = hash_key(key)
      row = db.query_one?("SELECT flow_id, 1 FROM api_keys WHERE key_hash = ?", hashed, as: {String?, Int32})
      return false unless row

      row[0].nil?
    end
  end

  # Flow files on disk under Server.files_root (IMPLEMENTATION_3_14.md §8).
  module FlowFiles
    def self.store(db : ::DB::Database, flow_id : String?, name : String, content : String) : String
      # Flat file names only: no separators, no traversal, no absolute paths.
      if name.empty? || name.includes?("..") || name.includes?("/") || name.includes?("\\") || name.starts_with?("/")
        raise Crysflow::BadRequestError.new("invalid file name: #{name.inspect}")
      end
      FileUtils.mkdir_p(Server.files_root)
      target = Server.flows_files_path(name)
      if File.exists?(target)
        raise Crysflow::ConflictError.new("file already exists: #{name.inspect}")
      end
      # Write to a temp file in the same directory, then rename into place
      # only after the DB row exists — a failed INSERT never leaves orphans
      # that later run flows could read.
      tmp = "#{target}.tmp-#{UUID.random.to_s}"
      File.write(tmp, content)
      begin
        id = UUID.random.to_s
        db.exec("INSERT INTO files (id, flow_id, path, mime_type, size, created_at) VALUES (?, ?, ?, ?, ?, ?)",
          id, flow_id, name, mime_for(name), content.bytesize.to_i64, Time.utc.to_rfc3339)
      rescue ex
        File.delete(tmp) if File.exists?(tmp)
        raise ex
      end
      File.rename(tmp, target)
      id
    end

    def self.list(db : ::DB::Database, flow_id : String?) : Array(Tuple(String, String, String?))
      if flow_id
        db.query_all("SELECT id, path, mime_type FROM files WHERE flow_id = ? ORDER BY created_at DESC",
          flow_id, as: {String, String, String?})
      else
        db.query_all("SELECT id, path, mime_type FROM files ORDER BY created_at DESC",
          as: {String, String, String?})
      end
    end

    def self.delete(db : ::DB::Database, id : String) : Bool
      row = db.query_one?("SELECT path FROM files WHERE id = ?", id, as: String)
      return false unless row

      path = Server.flows_files_path(row)
      File.delete(path) if File.exists?(path)
      db.exec("DELETE FROM files WHERE id = ?", id).rows_affected > 0
    end

    def self.mime_for(name : String) : String
      case File.extname(name).downcase
      when ".txt"          then "text/plain"
      when ".md"           then "text/markdown"
      when ".csv"          then "text/csv"
      when ".json"         then "application/json"
      when ".pdf"          then "application/pdf"
      when ".png"          then "image/png"
      when ".jpg", ".jpeg" then "image/jpeg"
      when ".mp3"          then "audio/mpeg"
      when ".wav"          then "audio/wav"
      else                      "application/octet-stream"
      end
    end
  end

  # Share-menu snippets generated from the flow endpoint.
  module Snippets
    def self.for_flow(flow_id : String, base_url : String, api_key : String = "YOUR_API_KEY") : Hash(String, String)
      endpoint = "#{base_url}/api/v1/run/#{flow_id}"
      {
        "curl" => <<-CURL,
          curl -X POST #{endpoint} \\
            -H "Content-Type: application/json" \\
            -H "x-api-key: #{api_key}" \\
            -d '{"input_value": "Hello"}'
          CURL
        "python" => <<-PY,
          import requests

          response = requests.post(
              "#{endpoint}",
              headers={"x-api-key": "#{api_key}"},
              json={"input_value": "Hello"},
          )
          print(response.json())
          PY
        "javascript" => <<-JS,
          const response = await fetch("#{endpoint}", {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              "x-api-key": "#{api_key}",
            },
            body: JSON.stringify({ input_value: "Hello" }),
          });
          console.log(await response.json());
          JS
        "crystal" => <<-CR,
          require "http"
          require "json"

          response = HTTP::Client.post(
            "#{endpoint}",
            headers: HTTP::Headers{
              "Content-Type" => "application/json",
              "x-api-key"    => "#{api_key}",
            },
            body: {"input_value" => "Hello"}.to_json,
          )
          puts response.body
          CR
      }
    end
  end
end
