require "base64"

module Crysflow
  # Runtime configuration, loaded from environment variables at boot.
  #
  # `.env` at the repo root is read in `development` only (real environment
  # wins over file values). The store is inferred from the database URL
  # scheme (`postgres://` -> Postgres, anything else -> SQLite) unless
  # `CRYSFLOW_STORE` says otherwise. `CRYSFLOW_SECRET_KEY` (ADR-0003) must
  # decode - base64 or hex - to exactly 32 bytes; it may stay empty only
  # when `env == "test"`.
  struct Config
    class Error < Exception
    end

    enum Store
      Sqlite
      Postgres
    end

    getter host : String
    getter port : Int32
    getter env : String
    getter store : Store
    getter database_url : String
    getter secret_key : String
    getter allow_custom_components : Bool
    getter allow_code_execution : Bool
    getter auth_required : Bool
    getter allow_private_urls : Bool

    def initialize(
      @host : String = "0.0.0.0",
      @port : Int32 = 3000,
      @env : String = "development",
      @store : Store = Store::Sqlite,
      @database_url : String = "./crysflow.db",
      @secret_key : String = "",
      @allow_custom_components : Bool = true,
      @allow_code_execution : Bool = false,
      @auth_required : Bool = false,
      @allow_private_urls : Bool = false,
    )
    end

    def self.from_env(
      vars : Hash(String, String) = ENV.to_h,
      dotenv_path : String? = ".env",
    ) : Config
      file_values = dotenv_path ? parse_dotenv(dotenv_path, vars) : {} of String => String
      get = ->(key : String) { vars[key]? || file_values[key]? }

      host = get.call("CRYSFLOW_HOST") || "0.0.0.0"
      env_name = get.call("CRYSFLOW_ENV") || "development"

      port_raw = get.call("CRYSFLOW_PORT")
      port = port_raw ? parse_port(port_raw) : 3000

      database_url = get.call("CRYSFLOW_DATABASE_URL") || "./crysflow.db"
      store = parse_store(get.call("CRYSFLOW_STORE"), database_url)

      secret_key = get.call("CRYSFLOW_SECRET_KEY") || ""
      validate_secret_key(secret_key, env_name)

      new(
        host: host,
        port: port,
        env: env_name,
        store: store,
        database_url: database_url,
        secret_key: secret_key,
        # Custom components are OFF by default outside development: compiling
        # and running user code must be an explicit opt-in (review finding #1).
        allow_custom_components: parse_bool("CRYSFLOW_ALLOW_CUSTOM_COMPONENTS", get.call("CRYSFLOW_ALLOW_CUSTOM_COMPONENTS"), false),
        allow_code_execution: parse_bool("CRYSFLOW_ALLOW_CODE_EXECUTION", get.call("CRYSFLOW_ALLOW_CODE_EXECUTION"), false),
        auth_required: parse_bool("CRYSFLOW_AUTH_REQUIRED", get.call("CRYSFLOW_AUTH_REQUIRED"), env_name != "test" && env_name != "development"),
        allow_private_urls: parse_bool("CRYSFLOW_ALLOW_PRIVATE_URLS", get.call("CRYSFLOW_ALLOW_PRIVATE_URLS"), false),
      )
    end

    # Minimal `.env` reader (no dependency): blank lines and `#` comments are
    # skipped, surrounding single/double quotes are stripped, and keys already
    # present in `real_env` keep their environment value.
    def self.parse_dotenv(path : String, real_env : Hash(String, String)) : Hash(String, String)
      values = {} of String => String
      return values unless File.exists?(path)

      File.each_line(path) do |line|
        line = line.strip
        next if line.empty? || line.starts_with?("#")

        key, sep, value = line.partition("=")
        next if sep.empty?

        key = key.strip
        next if real_env.has_key?(key)

        values[key] = value.strip.strip('"').strip('\'')
      end
      values
    end

    private def self.parse_port(raw : String) : Int32
      port = raw.to_i32?
      unless port && (1..65535).covers?(port)
        raise Error.new("CRYSFLOW_PORT must be an integer between 1 and 65535 (got: #{raw.inspect})")
      end
      port
    end

    private def self.parse_store(raw : String?, database_url : String) : Store
      case raw
      when nil, ""
        (database_url.starts_with?("postgres://") || database_url.starts_with?("postgresql://")) ? Store::Postgres : Store::Sqlite
      when "sqlite"
        Store::Sqlite
      when "postgres"
        Store::Postgres
      else
        raise Error.new("CRYSFLOW_STORE must be \"sqlite\" or \"postgres\" (got: #{raw.inspect})")
      end
    end

    private def self.parse_bool(name : String, raw : String?, default : Bool) : Bool
      case raw
      when nil, "" then default
      when "true"  then true
      when "false" then false
      else
        raise Error.new("#{name} must be \"true\" or \"false\" (got: #{raw.inspect})")
      end
    end

    private def self.validate_secret_key(secret_key : String, env_name : String) : Nil
      if secret_key.empty?
        return if env_name == "test"

        raise Error.new("CRYSFLOW_SECRET_KEY is required: provide a 32-byte key (base64 or hex) — empty is only allowed when CRYSFLOW_ENV=test")
      end
      return if secret_bytes(secret_key).try(&.size) == 32

      raise Error.new("CRYSFLOW_SECRET_KEY must decode (base64 or hex) to exactly 32 bytes")
    end

    private def self.secret_bytes(secret_key : String) : Bytes?
      decoded = begin
        Base64.decode(secret_key)
      rescue
        nil
      end
      # A hex key made only of base64-alphabet characters (e.g. "00" * 32)
      # also decodes as base64, to the wrong length: only accept a 32-byte
      # base64 result, otherwise fall through to hex decoding.
      return decoded if decoded && decoded.size == 32
      return decoded unless secret_key.size.even? && secret_key.matches?(/\A[0-9a-fA-F]+\z/)

      bytes = Bytes.new(secret_key.size // 2)
      raw = secret_key.to_slice
      i = 0
      while i < raw.size
        bytes[i // 2] = (hex_nibble(raw[i]) << 4) | hex_nibble(raw[i + 1])
        i += 2
      end
      bytes
    end

    private def self.hex_nibble(byte : UInt8) : UInt8
      case byte
      when 48..57 then (byte - 48).to_u8 # '0'..'9'
      when 65..70 then (byte - 55).to_u8 # 'A'..'F'
      else             (byte - 87).to_u8 # 'a'..'f' (regex-validated by caller)
      end
    end
  end
end
