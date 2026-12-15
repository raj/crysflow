require "json"

module Crysflow
  # Flow-as-MCP-server (IMPLEMENTATION_3_14.md §8): each `mcp_enabled` flow
  # is exposed as one MCP tool over JSON-RPC 2.0 HTTP. Also serves the
  # embeddable chat widget script.
  module McpServer
    PROTOCOL = "2024-11-05"

    def self.tools_list(flows : Array(Flow::Flow)) : JSON::Any
      tools = [] of JSON::Any
      flows.each do |flow|
        next unless flow.mcp_enabled

        tools << JSON::Any.new({
          "name"        => JSON::Any.new(flow.endpoint_name || flow.name),
          "description" => JSON::Any.new(flow.description),
          "inputSchema" => JSON::Any.new(input_schema_for(flow)),
        })
      end
      JSON::Any.new({"tools" => JSON::Any.new(tools)})
    end

    def self.input_schema_for(flow : Flow::Flow) : Hash(String, JSON::Any)
      properties = {} of String => JSON::Any
      flow.graph.nodes.each do |node|
        next unless node.type.ends_with?("Input")

        node.fields.each_value do |field|
          properties[field.name] = JSON::Any.new({
            "type"        => JSON::Any.new(field.type == "other" ? "string" : field.type),
            "description" => JSON::Any.new(field.display_name),
          })
        end
      end
      {
        "type"       => JSON::Any.new("object"),
        "properties" => JSON::Any.new(properties),
      }
    end

    def self.handle(
      request : JSON::Any,
      flows : Array(Flow::Flow),
      runner : Proc(Flow::Flow, JSON::Any, Hash(String, JSON::Any)),
    ) : JSON::Any?
      obj = request.as_h? || return error_response(nil, -32600, "Invalid Request")
      id = obj["id"]?
      method = obj["method"]?.try(&.as_s?) || ""
      params = obj["params"]? || JSON::Any.new({} of String => JSON::Any)

      case method
      when "initialize"
        result(id, {
          "protocolVersion" => JSON::Any.new(PROTOCOL),
          "capabilities"    => JSON::Any.new({"tools" => JSON::Any.new({} of String => JSON::Any)}),
          "serverInfo"      => JSON::Any.new({
            "name"    => JSON::Any.new("crysflow"),
            "version" => JSON::Any.new(Crysflow::VERSION),
          }),
        })
      when "notifications/initialized"
        nil
      when "tools/list"
        result(id, tools_list(flows).as_h)
      when "tools/call"
        call_tool(params, flows, runner, id)
      when "ping"
        result(id, {} of String => JSON::Any)
      else
        error_response(id, -32601, "Method not found: #{method}")
      end
    end

    private def self.call_tool(
      params : JSON::Any,
      flows : Array(Flow::Flow),
      runner : Proc(Flow::Flow, JSON::Any, Hash(String, JSON::Any)),
      id : JSON::Any?,
    ) : JSON::Any
      name = params["name"]?.try(&.as_s?) || ""
      arguments = params["arguments"]? || JSON::Any.new({} of String => JSON::Any)
      flow = flows.find { |f| f.mcp_enabled && (f.endpoint_name || f.name) == name }
      unless flow
        return result(id, {
          "content" => JSON::Any.new([JSON::Any.new({"type" => JSON::Any.new("text"), "text" => JSON::Any.new("unknown tool: #{name}")})]),
          "isError" => JSON::Any.new(true),
        })
      end

      begin
        outputs = runner.call(flow, arguments)
        text = outputs.map { |k, v| "#{k}: #{v.to_json}" }.join("\n")
        result(id, {
          "content" => JSON::Any.new([JSON::Any.new({"type" => JSON::Any.new("text"), "text" => JSON::Any.new(text)})]),
          "isError" => JSON::Any.new(false),
        })
      rescue ex : Crysflow::Error
        result(id, {
          "content" => JSON::Any.new([JSON::Any.new({"type" => JSON::Any.new("text"), "text" => JSON::Any.new(ex.message || "error")})]),
          "isError" => JSON::Any.new(true),
        })
      end
    end

    private def self.result(id : JSON::Any?, payload : Hash(String, JSON::Any)) : JSON::Any
      response = {
        "jsonrpc" => JSON::Any.new("2.0"),
        "result"  => JSON::Any.new(payload),
      }
      response["id"] = id if id
      JSON::Any.new(response)
    end

    private def self.error_response(id : JSON::Any?, code : Int32, message : String) : JSON::Any
      response = {
        "jsonrpc" => JSON::Any.new("2.0"),
        "error"   => JSON::Any.new({
          "code"    => JSON::Any.new(code),
          "message" => JSON::Any.new(message),
        }),
      }
      response["id"] = id if id
      JSON::Any.new(response)
    end
  end
end
