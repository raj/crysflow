require "json"

module Crysflow::Components
  # Chat memory: a session-scoped history handle the Agent consumes.
  # Storage: windowed in-memory history (session -> BaseChatHistory).
  @[Crysflow::Components::Component]
  class ChatMemoryComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("memory")

    @@histories = {} of String => LangChain::Memory::BaseChatHistory
    @@mutex = Mutex.new

    # Histories are scoped per flow: two flows sharing a session id never
    # read each other's conversation (review C6). Sessions are also
    # attacker-chosen, so a plain session id is never a global key.
    def self.history_for(flow_id : String, session_id : String, k : Int32) : LangChain::Memory::BaseChatHistory
      key = "#{flow_id}/#{session_id}"
      @@mutex.synchronize do
        @@histories[key] ||= LangChain::Memory::WindowBufferMemory.new(k: k)
      end
    end

    def self.clear : Nil
      @@mutex.synchronize { @@histories.clear }
      nil
    end

    def self.session_messages(flow_id : String, session_id : String) : Array(LangChain::Core::Message)
      history = @@mutex.synchronize { @@histories["#{flow_id}/#{session_id}"]? }
      history ? history.messages : [] of LangChain::Core::Message
    end

    def self.definition : Definition
      DSL.definition(
        name: "ChatMemory", display_name: "Chat Memory",
        description: "Conversation memory (windowed chat history keyed by session id).",
        icon: "History", category: "Memory",
        base_classes: ["Memory"],
        params: [
          DSL.param("session_id", widget: "StrInput", type: "str",
            default: JSON::Any.new(""), advanced: true,
            info: "If empty, the run's session id is used."),
          DSL.param("k", widget: "IntInput", type: "int",
            default: JSON::Any.new(10), advanced: true,
            info: "Number of recent message pairs kept."),
        ],
        outputs: [DSL.output("memory", "__output_memory", ["Memory"])],
        module_path: "Crysflow::Components::ChatMemoryComponent")
    end

    def __output_memory(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      session_id = inputs.field_str("session_id")
      session_id = inputs.context.session_id || "default" if session_id.empty?
      k = inputs.field_int("k", 10)
      k = 1 if k < 1
      history = self.class.history_for(inputs.context.flow_id, session_id, k)
      Crysflow::Engine::PortValue.new("Memory", history)
    end
  end

  # Calculator tool: a safe arithmetic evaluator (no eval of arbitrary code).
  class CalculatorTool < LangChain::Core::Tool
    def name : String
      "calculator"
    end

    def description : String
      "Evaluate an arithmetic expression (e.g. '2 * (3 + 4)')."
    end

    def parameters_schema : JSON::Any
      JSON.parse(%({
        "type": "object",
        "properties": {"expression": {"type": "string", "description": "Arithmetic expression."}},
        "required": ["expression"]
      }))
    end

    def call(args_json : String) : String
      parsed = JSON.parse(args_json)
      obj = parsed.as_h? || raise Calculator::Error.new("calculator arguments must be a JSON object")
      expression = obj["expression"]?.try(&.as_s?) || ""
      Calculator.evaluate(expression).to_s
    rescue ex : Calculator::Error
      ex.message.not_nil!
    rescue ex : JSON::ParseException
      "error: invalid calculator arguments: #{ex.message}"
    end
  end

  # Recursive-descent arithmetic evaluator: + - * / % parentheses, unary -.
  module Calculator
    class Error < Exception
    end

    def self.evaluate(expression : String) : Float64
      parser = Parser.new(expression)
      value = parser.parse_expression
      parser.skip_spaces
      raise Error.new("unexpected trailing characters") unless parser.at_end?

      value
    end

    class Parser
      def initialize(@text : String)
        @pos = 0
      end

      def at_end? : Bool
        @pos >= @text.size
      end

      def skip_spaces : Nil
        while @pos < @text.size && @text[@pos] == ' '
          @pos += 1
        end
        nil
      end

      def parse_expression : Float64
        value = parse_term
        loop do
          skip_spaces
          case peek
          when '+'
            advance
            value += parse_term
          when '-'
            advance
            value -= parse_term
          else
            break
          end
        end
        value
      end

      def parse_term : Float64
        value = parse_factor
        loop do
          skip_spaces
          case peek
          when '*'
            advance
            value *= parse_factor
          when '/'
            advance
            divisor = parse_factor
            raise Error.new("division by zero") if divisor == 0

            value /= divisor
          when '%'
            advance
            divisor = parse_factor
            raise Error.new("division by zero") if divisor == 0

            value %= divisor
          else
            break
          end
        end
        value
      end

      def parse_factor : Float64
        skip_spaces
        case peek
        when '-'
          advance
          -parse_factor
        when '+'
          advance
          parse_factor
        when '('
          advance
          value = parse_expression
          skip_spaces
          raise Error.new("missing closing parenthesis") unless peek == ')'

          advance
          value
        else
          parse_number
        end
      end

      private def parse_number : Float64
        skip_spaces
        start = @pos
        seen_digit = false
        while @pos < @text.size && (@text[@pos].ascii_number? || @text[@pos] == '.')
          seen_digit = true if @text[@pos].ascii_number?
          @pos += 1
        end
        unless seen_digit
          raise Error.new("expected a number at position #{@pos}")
        end
        @text[start...@pos].to_f64
      end

      private def peek : Char?
        @pos < @text.size ? @text[@pos] : nil
      end

      private def advance : Nil
        @pos += 1
        nil
      end
    end
  end

  # Calculator component: exposes the CalculatorTool as a Tool port.
  @[Crysflow::Components::Component]
  class CalculatorComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("tool")

    def self.definition : Definition
      DSL.definition(
        name: "Calculator", display_name: "Calculator",
        description: "Arithmetic calculator tool.",
        icon: "Calculator", category: "Tools", bundle: "Tools",
        base_classes: ["Tool"],
        params: [
          DSL.param("tool_name", widget: "StrInput", type: "str",
            default: JSON::Any.new("calculator")),
        ],
        outputs: [DSL.output("tool", "__output_tool", ["Tool"], tool_mode: true)],
        module_path: "Crysflow::Components::CalculatorComponent")
    end

    def __output_tool(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      Crysflow::Engine::PortValue.new("Tool", CalculatorTool.new.as(LangChain::Core::Tool))
    end
  end

  # API Request tool: generic HTTP call.
  class ApiRequestTool < LangChain::Core::Tool
    def initialize(@url : String, @method : String = "GET",
                   @headers : Hash(String, String) = {} of String => String,
                   @body : String? = nil)
    end

    def name : String
      "api_request"
    end

    def description : String
      "Make an HTTP request to #{@url} (#{@method})."
    end

    def parameters_schema : JSON::Any
      JSON.parse(%({
        "type": "object",
        "properties": {
          "url": {"type": "string"},
          "method": {"type": "string", "enum": ["GET", "POST", "PUT", "DELETE", "PATCH"]},
          "body": {"type": "string"}
        },
        "required": ["url"]
      }))
    end

    def call(args_json : String) : String
      args = JSON.parse(args_json)
      url = args["url"]?.try(&.as_s?) || @url
      method = (args["method"]?.try(&.as_s?) || @method).upcase
      body = args["body"]?.try(&.as_s?) || @body

      uri = DataSupport.guarded_url(url)
      hdrs = HTTP::Headers.new
      @headers.each { |k, v| hdrs[k] = v }
      captured_status : HTTP::Status? = nil
      captured_body = ""
      read_capped = ->(resp : HTTP::Client::Response) {
        captured_status = resp.status
        remaining = DataSupport::MAX_HTTP_BYTES.to_i64
        buffer = Bytes.new(16_384)
        io = IO::Memory.new
        loop do
          n = resp.body_io.read(buffer)
          break if n == 0

          remaining -= n
          raise Crysflow::UpstreamError.new("response too large") if remaining < 0

          io.write(buffer[0, n])
        end
        io.to_s
      }
      captured_body = case method
                      when "POST"   then HTTP::Client.post(uri, headers: hdrs, body: body, &read_capped)
                      when "PUT"    then HTTP::Client.put(uri, headers: hdrs, body: body, &read_capped)
                      when "PATCH"  then HTTP::Client.patch(uri, headers: hdrs, body: body, &read_capped)
                      when "DELETE" then HTTP::Client.delete(uri, headers: hdrs, &read_capped)
                      else               HTTP::Client.get(uri, headers: hdrs, &read_capped)
                      end
      "HTTP #{captured_status.not_nil!.code}\n#{captured_body[0, 100_000]}"
    rescue ex : JSON::ParseException | URI::Error | Socket::Error | IO::Error | Crysflow::ForbiddenError
      "error: #{ex.message}"
    end
  end

  @[Crysflow::Components::Component]
  class ApiRequestComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("tool")

    def self.definition : Definition
      DSL.definition(
        name: "APIRequest", display_name: "API Request",
        description: "Make an HTTP request to a URL.",
        icon: "Globe", category: "Tools", bundle: "Tools",
        base_classes: ["Tool"],
        params: [
          DSL.param("url", widget: "StrInput", type: "str", required: true),
          DSL.param("method", widget: "DropdownInput", type: "str",
            default: JSON::Any.new("GET"), options: ["GET", "POST", "PUT", "DELETE", "PATCH"]),
          DSL.param("body", widget: "MultilineInput", type: "str", advanced: true, multiline: true),
        ],
        outputs: [DSL.output("tool", "__output_tool", ["Tool"], tool_mode: true)],
        module_path: "Crysflow::Components::ApiRequestComponent")
    end

    def __output_tool(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      tool = ApiRequestTool.new(
        url: inputs.field_str("url"),
        method: inputs.field_str("method", "GET"),
        body: (b = inputs.field_str("body"); b.empty? ? nil : b))
      Crysflow::Engine::PortValue.new("Tool", tool.as(LangChain::Core::Tool))
    end
  end

  # File tools: read/write/list under the flow files root (path-jailed).
  class FileTool < LangChain::Core::Tool
    def initialize(@operation : String)
    end

    def name : String
      "file_#{@operation}"
    end

    def description : String
      case @operation
      when "read"  then "Read a text file from the flow files area."
      when "write" then "Write a text file into the flow files area."
      else              "List files in the flow files area."
      end
    end

    def parameters_schema : JSON::Any
      case @operation
      when "read"
        JSON.parse(%({"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}))
      when "write"
        JSON.parse(%({"type":"object","properties":{"name":{"type":"string"},"content":{"type":"string"}},"required":["name","content"]}))
      else
        JSON.parse(%({"type":"object","properties":{}}))
      end
    end

    def call(args_json : String) : String
      args = JSON.parse(args_json)
      case @operation
      when "read"
        File.read(Server.flows_files_path(args["name"].as_s))
      when "write"
        path = Server.flows_files_path(args["name"].as_s)
        File.write(path, args["content"]?.try(&.as_s?) || "")
        "written: #{args["name"].as_s}"
      else
        Dir.children(Server.files_root).join(", ")
      end
    rescue ex : Exception
      "error: #{ex.message}"
    end
  end

  @[Crysflow::Components::Component]
  class FileToolsComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("tools")

    def self.definition : Definition
      DSL.definition(
        name: "FileTools", display_name: "File Tools",
        description: "Read, write and list files in the flow files area.",
        icon: "FolderOpen", category: "Tools", bundle: "Tools",
        base_classes: ["Tool"],
        params: [] of Param,
        outputs: [DSL.output("tools", "__output_tools", ["Tool"], tool_mode: true)],
        module_path: "Crysflow::Components::FileToolsComponent")
    end

    def __output_tools(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      toolset = Crysflow::Engine::ToolSetHandle.new([
        FileTool.new("read").as(LangChain::Core::Tool),
        FileTool.new("write").as(LangChain::Core::Tool),
        FileTool.new("list").as(LangChain::Core::Tool),
      ])
      Crysflow::Engine::PortValue.new("Tool", toolset)
    end
  end
end
