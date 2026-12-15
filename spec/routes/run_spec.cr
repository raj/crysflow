require "../support/app"

def starter_echo_flow : Crysflow::Flow::Flow
  Crysflow::Flow::Flow.new(
    name: "echo-test",
    id: "echo-test",
    description: "starter echo flow",
    graph: Crysflow::Flow::Graph.new(
      nodes: [
        Crysflow::Flow::Node.new(id: "ChatInput-1", type: "ChatInput", display_name: "Chat Input",
          fields: {"input_value" => Crysflow::Flow::Field.new(name: "input_value", type: "str", value: JSON::Any.new("hello"))},
          field_order: ["input_value"],
          outputs: [Crysflow::Flow::Output.new(name: "message", types: ["Message"])]),
        Crysflow::Flow::Node.new(id: "EchoLLM-1", type: "EchoLLM", display_name: "Echo LLM",
          fields: {"input_value" => Crysflow::Flow::Field.new(name: "input_value", type: "other", input_types: ["Message"])},
          field_order: ["input_value"],
          outputs: [Crysflow::Flow::Output.new(name: "out", types: ["Message"])]),
        Crysflow::Flow::Node.new(id: "ChatOutput-1", type: "ChatOutput", display_name: "Chat Output",
          fields: {"input_value" => Crysflow::Flow::Field.new(name: "input_value", type: "other", input_types: ["Message"])},
          field_order: ["input_value"],
          outputs: [Crysflow::Flow::Output.new(name: "message", types: ["Message"])]),
      ],
      edges: [
        Crysflow::Flow::Edge.new(source: "ChatInput-1", target: "EchoLLM-1",
          source_handle: Crysflow::Flow::Handle.new("ChatInput-1", "message", ["Message"], "ChatInput"),
          target_handle: Crysflow::Flow::Handle.new("EchoLLM-1", "input_value", ["Message"], "other")),
        Crysflow::Flow::Edge.new(source: "EchoLLM-1", target: "ChatOutput-1",
          source_handle: Crysflow::Flow::Handle.new("EchoLLM-1", "out", ["Message"], "EchoLLM"),
          target_handle: Crysflow::Flow::Handle.new("ChatOutput-1", "input_value", ["Message"], "other")),
      ],
    ),
  )
end

describe "flow run routes" do
  before_all do
    configure_test_app
    Crysflow::Server.flow_store = Crysflow::FlowStore.new
    Crysflow::Server.global_variables = {} of String => String
    Crysflow::Server.flow_store.save(starter_echo_flow)
  end

  it "runs the stored echo flow and returns terminal outputs" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/run/echo-test",
      HTTP::Headers{"Content-Type" => "application/json"}, "{}"))
    response.status_code.should eq(200)
    body = JSON.parse(response.body)
    body["outputs"]["ChatOutput-1"].as_s.should eq("hello")
    body["run_id"].as_s.should_not be_empty
  end

  it "seeds Chat Input from the top-level input_value" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/run/echo-test",
      HTTP::Headers{"Content-Type" => "application/json"}, %({"input_value": "bonjour"})))
    response.status_code.should eq(200)
    JSON.parse(response.body)["outputs"]["ChatOutput-1"].as_s.should eq("bonjour")
  end

  it "404s on an unknown flow id" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/run/nope"))
    response.status_code.should eq(404)
    JSON.parse(response.body)["error"]["type"].as_s.should eq("not_found")
  end

  it "streams run events over SSE" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/run/echo-test/stream",
      HTTP::Headers{"Content-Type" => "application/json"}, "{}"))
    response.status_code.should eq(200)
    response.headers["Content-Type"].includes?("text/event-stream").should be_true

    events = response.body.each_line.select { |line| line.starts_with?("data: ") }
      .map { |line| JSON.parse(line[6..]) }.to_a
    events.empty?.should be_false
    events.first["kind"].as_s.should eq("run_started")
    events.last["kind"].as_s.should eq("run_completed")
    tokens = events.select { |e| e["kind"].as_s == "token" }.map { |e| e["data"]["delta"].as_s }
    tokens.join.should eq("hello")
  end

  it "validates a posted flow document" do
    raw = File.read("examples/flows/simple-agent.flow.json")
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/validate",
      HTTP::Headers{"Content-Type" => "application/json"}, raw))
    response.status_code.should eq(200)
    body = JSON.parse(response.body)
    # The Simple Agent example is fully covered by the registry now
    # (Agent, OpenAICompatibleModel, Calculator, ChatMemory...).
    body["valid"].as_bool?.should be_true
    codes = body["issues"].as_a.map { |i| i["code"].as_s }
    codes.includes?("unknown_component").should be_false

    response2 = call_request_on_app(HTTP::Request.new("POST", "/api/v1/validate",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"name":"x","data":{"nodes":[],"edges":[],"viewport":{"x":0,"y":0,"zoom":1}}})))
    JSON.parse(response2.body)["valid"].as_bool?.should be_true
  end

  it "rejects malformed JSON bodies with the typed 400" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/validate",
      HTTP::Headers{"Content-Type" => "application/json"}, "{nope"))
    response.status_code.should eq(400)
    JSON.parse(response.body)["error"]["type"].as_s.should eq("bad_request")
  end
end
