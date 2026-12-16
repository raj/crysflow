require "json"

module Crysflow
  # MCP stdio transport (§8 completion): serve CrysFlow flows as MCP tools
  # over stdio for subprocess clients (IDEs, agents), plus the client side
  # (`McpTools` component) over `LangChain::MCP::Client.stdio`.
  module McpStdio
    # Runs the JSON-RPC loop on stdin/stdout until EOF.
    def self.serve_stdio(flows_provider : Proc(Array(Flow::Flow)), runner : Proc(Flow::Flow, JSON::Any, Hash(String, JSON::Any))) : Nil
      STDIN.each_line do |line|
        line = line.strip
        next if line.empty?

        begin
          request = JSON.parse(line)
        rescue JSON::ParseException
          next
        end
        response = McpServer.handle(request, flows_provider.call, runner)
        if response
          STDOUT.puts response.to_json
          STDOUT.flush
        end
      end
      nil
    end
  end
end

# POST /api/v1/mcp/stdio — start a stdio bridge described by a command:
# the server spawns it, forwards initialize/tools/list, and proxies calls
# through the CrysFlow executor. The simplest robust form: return the
# launch recipe clients can use locally (command + env), since the stdio
# transport itself is provided by `crysflow mcp-stdio` (see main).
# POST /api/v1/mcp/stdio — launch recipe for the stdio bridge. The secret
# key is deliberately NOT returned: clients spawn this command in an
# environment that already has CRYSFLOW_SECRET_KEY (same host/env), so
# echoing it over HTTP would merge a key compromise with a full-decrypt
# compromise.
post "/api/v1/mcp/stdio" do |env|
  env.response.content_type = "application/json"
  Crysflow::ApiKeys.authorize_admin!(env)
  {
    "command" => JSON::Any.new("crysflow"),
    "args"    => JSON::Any.new([JSON::Any.new("mcp-stdio")]),
    "env"     => JSON::Any.new({
      "CRYSFLOW_DATABASE_URL" => JSON::Any.new(Crysflow::Server.config.database_url),
      "CRYSFLOW_SECRET_KEY"   => JSON::Any.new("(from local environment)"),
    }),
    "note" => JSON::Any.new("Spawn this command with CRYSFLOW_SECRET_KEY already set locally; it speaks MCP JSON-RPC over stdio (initialize/tools/list/tools/call)."),
  }.to_json
end
