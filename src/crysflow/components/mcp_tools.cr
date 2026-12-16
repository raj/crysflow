require "json"

module Crysflow::Components
  # MCP Tools component: connects to an external MCP server over stdio and
  # exposes its tools to a connected Agent (ADR: MCP client side, §8).
  @[Crysflow::Components::Component]
  class McpToolsComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("tools")

    def self.definition : Definition
      DSL.definition(
        name: "MCPTools", display_name: "MCP Tools",
        description: "Connect to an MCP server over stdio and expose its tools to an Agent.",
        icon: "PlugZap", category: "Tools", bundle: "MCP",
        base_classes: ["Tool"],
        params: [
          DSL.param("command", widget: "StrInput", type: "str", required: true,
            default: JSON::Any.new("my-mcp-server"), info: "Server executable (stdio)."),
          DSL.param("args", widget: "StrInput", type: "str",
            default: JSON::Any.new(""), advanced: true,
            info: "Space-separated command arguments."),
          DSL.param("timeout_ms", widget: "IntInput", type: "int",
            default: JSON::Any.new(60000), advanced: true),
        ],
        outputs: [DSL.output("tools", "__output_tools", ["Tool"], tool_mode: true)],
        module_path: "Crysflow::Components::McpToolsComponent")
    end

    def __output_tools(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      command = inputs.field_str("command")
      args = inputs.field_str("args").split(" ").reject(&.empty?)
      timeout = inputs.field_int("timeout_ms", 60_000).milliseconds

      # The lib's MCP client already adapts server tools to Core::Tool.
      client = LangChain::MCP::Client.stdio(command, args: args, timeout: timeout)
      tools = client.list_tools

      Crysflow::Engine::PortValue.new("Tool",
        Crysflow::Engine::ToolSetHandle.new(tools))
    rescue ex : Exception
      raise Crysflow::UpstreamError.new("MCP server #{command.inspect} failed: #{ex.message}")
    end
  end
end
