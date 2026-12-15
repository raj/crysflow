require "json"
require "log"
require "uuid"

module Crysflow
  # Structured logging facade (IMPLEMENTATION_1_2.md §1.4): one JSON object
  # per line — {"ts":..., "level":..., "msg":..., "service":"crysflow", ...fields}.
  module Logging
    # Parses a level name ("debug"|"info"|"warn"|"error", case-insensitive).
    def self.level_for(name : String) : Log::Severity
      case name.downcase
      when "debug" then Log::Severity::Debug
      when "info"  then Log::Severity::Info
      when "warn"  then Log::Severity::Warn
      when "error" then Log::Severity::Error
      else
        raise ArgumentError.new("unknown log level: #{name.inspect} (expected debug|info|warn|error)")
      end
    end

    # Builds one JSON log line. Pure function — the formatter and tests share it.
    def self.json_line(
      level : Log::Severity,
      message : String,
      fields : Hash(String, JSON::Any) = {} of String => JSON::Any,
      ts : Time = Time.utc,
    ) : String
      obj = {
        "ts"      => JSON::Any.new(ts.to_rfc3339),
        "level"   => JSON::Any.new(level.to_s.downcase),
        "msg"     => JSON::Any.new(message),
        "service" => JSON::Any.new("crysflow"),
      }
      fields.each { |k, v| obj[k] = v }
      obj.to_json
    end

    def self.new_request_id : String
      UUID.random.to_s
    end

    # Configures the root logger. `json: false` keeps Crystal's human-readable
    # formatter for local development.
    def self.setup(level : Log::Severity, json : Bool = true) : Nil
      formatter = json ? Log::Formatter.new { |entry, io|
        io << json_line(entry.severity, entry.message, ts: entry.timestamp)
        io << '\n'
      } : Log::ShortFormat
      backend = Log::IOBackend.new(STDOUT, formatter: formatter)
      Log.setup(level: level, backend: backend)
    end
  end
end
