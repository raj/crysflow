require "../support/app"

private def ra_post(path : String, body : String, headers : Hash(String, String) = {} of String => String) : HTTP::Client::Response
  hdrs = HTTP::Headers{"Content-Type" => "application/json"}
  headers.each { |k, v| hdrs[k] = v }
  call_request_on_app(HTTP::Request.new("POST", path, hdrs, body))
end

describe "run-anywhere surfaces" do
  before_all do
    configure_test_app
    Crysflow::Components::Registry.boot!
    Crysflow::Server.flow_store = Crysflow::FlowStore.new
    Crysflow::Server.global_variables = {} of String => String

    repo = Crysflow::FlowRoutes.repository
    echo = Crysflow::Flow::Flow.new(
      name: "echo-flow", id: "echo-flow-id", description: "echo",
      mcp_enabled: true, endpoint_name: "echo",
      webhook: true,
      graph: Crysflow::Flow::Graph.new(
        nodes: [
          Crysflow::Flow::Node.new(id: "ChatInput-1", type: "ChatInput", display_name: "Chat Input",
            fields: {"input_value" => Crysflow::Flow::Field.new(name: "input_value", type: "str", value: JSON::Any.new("hello"))},
            field_order: ["input_value"],
            outputs: [Crysflow::Flow::Output.new(name: "message", types: ["Message"])]),
          Crysflow::Flow::Node.new(id: "ChatOutput-1", type: "ChatOutput", display_name: "Chat Output",
            fields: {"input_value" => Crysflow::Flow::Field.new(name: "input_value", type: "other", input_types: ["Message"])},
            field_order: ["input_value"],
            outputs: [Crysflow::Flow::Output.new(name: "message", types: ["Message"])]),
        ],
        edges: [
          Crysflow::Flow::Edge.new(source: "ChatInput-1", target: "ChatOutput-1",
            source_handle: Crysflow::Flow::Handle.new("ChatInput-1", "message", ["Message"], "ChatInput"),
            target_handle: Crysflow::Flow::Handle.new("ChatOutput-1", "input_value", ["Message"], "other")),
        ],
      ),
    )
    repo.create(echo)
    Crysflow::Server.flow_store.save(echo)
  end

  it "serves share snippets for curl/python/javascript/crystal" do
    response = json_request("GET", "/api/v1/flows/echo-flow-id/snippets")
    response.status.should eq(200)
    %w[curl python javascript crystal].each do |lang|
      response.json["snippets"][lang].as_s.should_not be_empty
    end
    response.json["snippets"]["crystal"].as_s.should contain("/api/v1/run/echo-flow-id")
  end

  it "runs a webhook flow by endpoint name" do
    response = ra_post("/api/v1/webhook/echo", %({"input_value": "via webhook"}))
    response.status_code.should eq(200)
    JSON.parse(response.body)["outputs"]["ChatOutput-1"].as_s.should eq("via webhook")
  end

  it "stores, lists and deletes flow files" do
    created = ra_post("/api/v1/flows/echo-flow-id/files", %({"name":"note.txt","content":"hi there"}))
    created.status_code.should eq(201)
    file_id = JSON.parse(created.body)["id"].as_s

    listed = json_request("GET", "/api/v1/flows/echo-flow-id/files")
    listed.json["files"].as_a.map { |f| f["name"].as_s }.should contain("note.txt")

    deleted = call_request_on_app(HTTP::Request.new("DELETE", "/api/v1/files/#{file_id}"))
    deleted.status_code.should eq(200)
    json_request("GET", "/api/v1/flows/echo-flow-id/files").json["files"].as_a.should be_empty
  end

  it "exposes MCP tools/list and tools/call over JSON-RPC" do
    listed = ra_post("/api/v1/mcp", %({"jsonrpc":"2.0","id":1,"method":"tools/list"}))
    listed.status_code.should eq(200)
    tools = JSON.parse(listed.body)["result"]["tools"].as_a
    tools.map { |t| t["name"].as_s }.should contain("echo")

    called = ra_post("/api/v1/mcp",
      %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"echo","arguments":{"input_value":"hello mcp"}}}))
    called.status_code.should eq(200)
    body = JSON.parse(called.body)
    body["result"]["content"][0]["text"].as_s.should contain("hello mcp")
    body["result"]["isError"].as_bool?.should be_false
  end

  it "serves the embed widget script" do
    response = call_request_on_app(HTTP::Request.new("GET", "/embed.js"))
    response.status_code.should eq(200)
    response.body.should contain("crysflow-widget")
  end

  it "creates, uses and revokes API keys" do
    # No keys yet: runs are open.
    open = ra_post("/api/v1/run/echo-flow-id", "{}")
    open.status_code.should eq(200)

    created = ra_post("/api/v1/api-keys", %({"name":"test-key","flow_id":"echo-flow"}))
    created.status_code.should eq(201)
    key_id = JSON.parse(created.body)["id"].as_s
    plain = JSON.parse(created.body)["key"].as_s
    plain.starts_with?("cfk_").should be_true

    denied = ra_post("/api/v1/run/echo-flow-id", "{}")
    denied.status_code.should eq(401)

    allowed = ra_post("/api/v1/run/echo-flow-id", "{}", {"x-api-key" => plain})
    allowed.status_code.should eq(200)

    # A second key keeps auth enforced after the first one is revoked.
    other = ra_post("/api/v1/api-keys", %({"name":"other-key","flow_id":"echo-flow"}))
    other.status_code.should eq(201)

    revoked = call_request_on_app(HTTP::Request.new("DELETE", "/api/v1/api-keys/#{key_id}"))
    revoked.status_code.should eq(200)
    denied_again = ra_post("/api/v1/run/echo-flow-id", "{}", {"x-api-key" => plain})
    denied_again.status_code.should eq(401)
  end

  it "manages global variables (masked in listings)" do
    created = ra_post("/api/v1/variables", %({"name":"MY_KEY","value":"secret-value"}))
    created.status_code.should eq(200)
    listed = json_request("GET", "/api/v1/variables")
    listed.json["variables"]["MY_KEY"].as_s.should eq("•••")
    deleted = call_request_on_app(HTTP::Request.new("DELETE", "/api/v1/variables/MY_KEY"))
    deleted.status_code.should eq(200)
  end
end
