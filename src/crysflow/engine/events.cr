require "json"

module Crysflow::Engine
  # One run event on the SSE stream (IMPLEMENTATION_1_2.md §2.4).
  # Wire format: one JSON object per SSE line, `data` preserved verbatim.
  struct RunEvent
    enum Kind
      RunStarted
      VertexStarted
      Token
      ToolCall
      ToolResult
      VertexCompleted
      RunCompleted
      RunFailed
      RunCancelled

      def wire_name : String
        case self
        in .run_started?      then "run_started"
        in .vertex_started?   then "vertex_started"
        in .token?            then "token"
        in .tool_call?        then "tool_call"
        in .tool_result?      then "tool_result"
        in .vertex_completed? then "vertex_completed"
        in .run_completed?    then "run_completed"
        in .run_failed?       then "run_failed"
        in .run_cancelled?    then "run_cancelled"
        end
      end
    end

    getter kind : Kind
    getter run_id : String
    getter vertex_id : String?
    getter data : JSON::Any
    getter ts : Time

    def initialize(
      @kind : Kind,
      @run_id : String,
      @vertex_id : String? = nil,
      @data : JSON::Any = JSON::Any.new({} of String => JSON::Any),
      @ts : Time = Time.utc,
    )
    end

    def self.obj(fields : Hash(String, JSON::Any)) : JSON::Any
      JSON::Any.new(fields)
    end

    def to_json_object : Hash(String, JSON::Any)
      obj = {
        "kind"   => JSON::Any.new(kind.wire_name),
        "run_id" => JSON::Any.new(run_id),
        "ts"     => JSON::Any.new(ts.to_rfc3339),
        "data"   => data,
      }
      obj["vertex_id"] = JSON::Any.new(vertex_id) if vertex_id
      obj
    end

    def to_json(io : IO) : Nil
      to_json_object.to_json(io)
    end

    # SSE line ("data: {...}\n\n") for direct response writing.
    def to_sse : String
      "data: #{to_json}\n\n"
    end
  end
end
