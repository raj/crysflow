module Crysflow
  # Server state and bootstrap (IMPLEMENTATION_1_2.md §1.6).
  #
  # Routes are registered at require time (Kemal DSL); they read the
  # configuration and database through this module at request time, which
  # keeps the app testable via `call_request_on_app` (see spec/support/app.cr).
  module Server
    @@config : Config?
    @@database : ::DB::Database?
    @@flow_store : FlowStore?
    @@global_variables : Hash(String, String) = {} of String => String
    @@templates_seeded : Bool = false

    def self.flow_store : FlowStore
      @@flow_store ||= FlowStore.new
    end

    def self.flow_store=(store : FlowStore?) : Nil
      @@flow_store = store
    end

    def self.global_variables : Hash(String, String)
      @@global_variables
    end

    def self.global_variables=(vars : Hash(String, String)) : Nil
      @@global_variables = vars
    end

    # Root directory holding uploaded flow files (loaders read from here).
    def self.files_root : String
      ENV["CRYSFLOW_FILES_DIR"]? || File.join(Dir.tempdir, "crysflow-files")
    end

    # Absolute path of a flow file by name; `..` segments are rejected and
    # the resolved path is prefix-checked against the files root (symlink
    # escapes included, when the target exists).
    def self.flows_files_path(name : String) : String
      if name.empty? || name.includes?("..") || name.starts_with?("/")
        raise Crysflow::BadRequestError.new("invalid file name: #{name.inspect}")
      end
      joined = File.join(files_root, name)
      if File.exists?(joined)
        real_root = File.exists?(files_root) ? File.realpath(files_root) : files_root
        real = File.realpath(joined)
        unless real == real_root || real.starts_with?(real_root + File::SEPARATOR)
          raise Crysflow::ForbiddenError.new("file escapes the files area: #{name.inspect}")
        end
        real
      else
        joined
      end
    end

    def self.config : Config
      @@config || raise Error.new(500, "server not configured: call Crysflow::Server.configure first")
    end

    def self.database : ::DB::Database
      @@database || raise Error.new(500, "database not configured: call Crysflow::Server.configure first")
    end

    # Test/internal hook: swap the database handle (e.g. a closed DB to
    # exercise the degraded-health path).
    def self.database=(db : ::DB::Database?) : Nil
      @@database = db
    end

    def self.configure(config : Config) : Nil
      @@config = config
      @@database = DB.connect(config)
      DB.migrate!(database, config.store)
      Components::Registry.boot!
      GlobalVariables.load_into_server(database)
      Auth.bootstrap_superuser(database)
      seed_templates
      nil
    end

    # Seeds starter template flows once (idempotent by name).
    def self.seed_templates : Nil
      return if @@templates_seeded

      repository = FlowRoutes.repository
      Templates::STARTERS.each do |template|
        flow = Flow::Flow.from_json(template[:json])
        next if repository.list.any? { |f| f.name == flow.name }

        repository.create(flow)
      end
      @@templates_seeded = true
      nil
    rescue ex
      STDERR.puts "crysflow: template seeding failed (will retry next configure): #{ex.message}"
      @@templates_seeded = false
      nil
    end

    # Serves the built frontend (frontend/dist) when present; the API
    # routes take precedence (registered first).
    def self.serve_frontend : Nil
      dist = ENV["CRYSFLOW_FRONTEND_DIR"]? || "frontend/dist"
      return unless File.directory?(dist)

      Kemal.config.serve_static = {"dir_index" => true, "gzip" => true}
      Kemal.config.public_folder = dist
      nil
    end

    def self.run(config : Config) : Nil
      configure(config)
      serve_frontend

      level_name = ENV["CRYSFLOW_LOG_LEVEL"]? || (config.env == "development" ? "debug" : "info")
      Logging.setup(Logging.level_for(level_name), json: config.env != "development")

      Kemal.config.port = config.port
      Kemal.config.host_binding = config.host
      Kemal.config.env = config.env
      Kemal.config.show_exceptions = config.env == "development"
      Kemal.run
    end
  end
end

# Request id + access log (IMPLEMENTATION_1_2.md §1.4).
before_all do |env|
  request_id = Crysflow::Logging.new_request_id
  env.set "crysflow.request_id", request_id
  env.set "crysflow.started_ns", Time.monotonic.total_nanoseconds.to_i64
  env.response.headers["X-Request-Id"] = request_id
end

after_all do |env|
  next if Crysflow::Server.config.env == "test"

  started_ns = env.get?("crysflow.started_ns").try(&.as(Int64))
  duration_ms = started_ns ? ((Time.monotonic.total_nanoseconds - started_ns) / 1_000_000) : 0
  fields = {
    "method"      => JSON::Any.new(env.request.method),
    "path"        => JSON::Any.new(env.request.path),
    "status"      => JSON::Any.new(env.response.status_code),
    "request_id"  => JSON::Any.new(env.get("crysflow.request_id").to_s),
    "duration_ms" => JSON::Any.new(duration_ms),
  }
  STDOUT.puts Crysflow::Logging.json_line(Log::Severity::Info, "request", fields)
end
