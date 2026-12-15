require "../spec_helper"

# Minimal Kemal test harness (same approach as kemal's own spec_helper):
# build the handler chain from the globally registered routes and dispatch
# a request without listening on a socket.

def build_main_handler
  Kemal.config.setup
  main_handler = Kemal.config.handlers.first
  current_handler = main_handler
  Kemal.config.handlers.each do |handler|
    current_handler.next = handler
    current_handler = handler
  end
  main_handler
end

def call_request_on_app(request : HTTP::Request) : HTTP::Client::Response
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  context = HTTP::Server::Context.new(request, response)
  build_main_handler.call(context)
  response.close
  io.rewind
  HTTP::Client::Response.from_io(io, decompress: false)
end

record TestResponse, status : Int32, json : JSON::Any, headers : HTTP::Headers

def json_request(method : String, path : String) : TestResponse
  response = call_request_on_app(HTTP::Request.new(method, path))
  TestResponse.new(
    status: response.status_code,
    json: JSON.parse(response.body),
    headers: response.headers,
  )
end

# Fresh in-memory app configuration; migrates the schema.
def configure_test_app : Crysflow::Config
  config = Crysflow::Config.new(env: "test", database_url: ":memory:")
  Crysflow::Server.configure(config)
  config
end
