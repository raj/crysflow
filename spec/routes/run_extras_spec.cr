require "../support/app"

describe "playground memory, single vertex and presence" do
  before_all do
    configure_test_app
    Crysflow::Components::Registry.boot!
    Crysflow::Server.flow_store = Crysflow::FlowStore.new
    Crysflow::Server.global_variables = {} of String => String

    flow = Crysflow::Flow::Flow.new(
      name: "echo-flow", id: "echo-flow-id", description: "echo",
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
    Crysflow::Server.flow_store.save(flow)
  end

  it "round-trips playground memory (get/put/delete)" do
    put = call_request_on_app(HTTP::Request.new("PUT", "/api/v1/run/echo-flow-id/memory?session_id=s1",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"messages":[{"role":"user","content":"hi"},{"role":"assistant","content":"hello"}]})))
    put.status_code.should eq(200)
    JSON.parse(put.body)["count"].as_i.should eq(2)

    got = json_request("GET", "/api/v1/run/echo-flow-id/memory?session_id=s1")
    got.status.should eq(200)
    got.json["messages"].as_a.map { |m| m["content"].as_s }.should eq(["hi", "hello"])

    cleared = call_request_on_app(HTTP::Request.new("DELETE", "/api/v1/run/echo-flow-id/memory?session_id=s1"))
    cleared.status_code.should eq(200)
    json_request("GET", "/api/v1/run/echo-flow-id/memory?session_id=s1").json["messages"].as_a.should be_empty
  end

  it "runs a single vertex with inline inputs" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/run/echo-flow-id/vertex/ChatInput-1",
      HTTP::Headers{"Content-Type" => "application/json"}, "{}"))
    response.status_code.should eq(200)
    body = JSON.parse(response.body)
    body["output"].as_s.should eq("hello")
    body["events"].as_a.map { |e| e["kind"].as_s }.should eq(["vertex_started", "vertex_completed"])
  end

  it "404s on an unknown vertex" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/run/echo-flow-id/vertex/Nope-9",
      HTTP::Headers{"Content-Type" => "application/json"}, "{}"))
    response.status_code.should eq(404)
  end

  it "tracks presence room membership" do
    Crysflow::PresenceHub.clear
    a = Channel(String).new(2)
    b = Channel(String).new(2)
    Crysflow::PresenceHub.join("echo-flow-id", a)
    Crysflow::PresenceHub.join("echo-flow-id", b)
    Crysflow::PresenceHub.members("echo-flow-id").should eq(2)

    Crysflow::PresenceHub.broadcast("echo-flow-id", a, "hello")
    select
    when _ = b.receive
    else
      fail "peer should receive the broadcast"
    end
    select
    when _ = a.receive
      fail "sender must not receive its own broadcast"
    else
    end

    Crysflow::PresenceHub.leave("echo-flow-id", a)
    Crysflow::PresenceHub.members("echo-flow-id").should eq(1)
  end
end
