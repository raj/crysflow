require "json"

module Crysflow
  # Base class of every error that maps to the typed JSON error body:
  #
  # ```
  # {"error": {"type": "validation_error", "message": "...", "details": {...}}}
  # ```
  class Error < Exception
    getter status : Int32
    getter details : Hash(String, JSON::Any)

    def initialize(@status : Int32, message : String, @details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(message)
    end

    # Machine-readable error type, e.g. "validation_error".
    def error_type : String
      "error"
    end

    def to_json_object : Hash(String, JSON::Any)
      {
        "error" => JSON::Any.new({
          "type"    => JSON::Any.new(error_type),
          "message" => JSON::Any.new(message || self.class.name),
          "details" => JSON::Any.new(details),
        }),
      }
    end

    def to_json(io : IO) : Nil
      to_json_object.to_json(io)
    end
  end

  # 400 — malformed request (bad JSON, missing required parameter, ...).
  class BadRequestError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(400, message, details)
    end

    def error_type : String
      "bad_request"
    end
  end

  # 404 — resource not found.
  class NotFoundError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(404, message, details)
    end

    def error_type : String
      "not_found"
    end
  end

  # 409 — conflict (e.g. stale version_token on flow save).
  class ConflictError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(409, message, details)
    end

    def error_type : String
      "conflict"
    end
  end

  # 422 — semantic validation failure (flow graph issues go in `details`).
  class ValidationError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(422, message, details)
    end

    def error_type : String
      "validation_error"
    end
  end

  # 502 — an upstream dependency (provider, tool, MCP server) failed.
  class UpstreamError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(502, message, details)
    end

    def error_type : String
      "upstream_error"
    end
  end

  # 405 — path exists, method not allowed.
  class MethodNotAllowedError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(405, message, details)
    end

    def error_type : String
      "method_not_allowed"
    end
  end

  # 401 — missing or invalid credentials.
  class UnauthorizedError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(401, message, details)
    end

    def error_type : String
      "unauthorized"
    end
  end

  # 403 — authenticated but not allowed.
  class ForbiddenError < Error
    def initialize(message : String, details : Hash(String, JSON::Any) = {} of String => JSON::Any)
      super(403, message, details)
    end

    def error_type : String
      "forbidden"
    end
  end
end
