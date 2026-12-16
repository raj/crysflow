# Entry points:
#   crysflow            — HTTP server (API + embedded frontend)
#   crysflow mcp-stdio  — MCP server over stdio (JSON-RPC lines on stdin/stdout)
require "./crysflow"

if ARGV.includes?("mcp-stdio")
  config = Crysflow::Config.from_env
  Crysflow::Server.configure(config)
  Crysflow::McpStdio.serve_stdio(
    -> { Crysflow::FlowRoutes.repository.list },
    ->(flow : Crysflow::Flow::Flow, arguments : JSON::Any) {
      Crysflow::RunAnywhere.run_flow(flow, arguments)
    })
else
  Crysflow::Server.run(Crysflow::Config.from_env)
end
