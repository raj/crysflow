require "../support/app"
require "../../src/crysflow/secrets"

private def sec_post(path : String, body : String) : HTTP::Client::Response
  call_request_on_app(HTTP::Request.new("POST", path,
    HTTP::Headers{"Content-Type" => "application/json"}, body))
end

describe Crysflow::Secrets do
  it "round-trips AES-GCM encrypted values" do
    config = Crysflow::Config.new(env: "test", database_url: ":memory:",
      secret_key: Base64.strict_encode(Bytes.new(32, 7_u8)))
    Crysflow::Server.configure(config)

    stored = Crysflow::Secrets.encrypt("sk-secret-123")
    stored.starts_with?("v1:").should be_true
    stored.includes?("sk-secret").should be_false
    Crysflow::Secrets.decrypt(stored).should eq("sk-secret-123")
    expect_raises(Crysflow::Error, /unsupported format/) do
      Crysflow::Secrets.decrypt("plain")
    end
  end

  it "persists variables encrypted and resolves them over env" do
    config = Crysflow::Config.new(env: "test", database_url: ":memory:",
      secret_key: Base64.strict_encode(Bytes.new(32, 7_u8)))
    Crysflow::Server.configure(config)
    db = Crysflow::Server.database
    Crysflow::GlobalVariables.set(db, "MY_SECRET", "db-value", secret: true)
    row = db.query_one("SELECT value FROM global_variables WHERE name = 'MY_SECRET'", as: String)
    row.starts_with?("v1:").should be_true
    Crysflow::GlobalVariables.resolve(db, "MY_SECRET").should eq("db-value")
  end
end

describe "custom components, bundles and monitoring surfaces" do
  before_all do
    configure_test_app
    Crysflow::Components::Registry.boot!
    Crysflow::Server.flow_store = Crysflow::FlowStore.new
    Crysflow::Server.global_variables = {} of String => String

    Crysflow::Server.flow_store.save(Crysflow::Flow::Flow.new(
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
    ))
  end

  it "serves code view and fork for a registered component" do
    view = json_request("GET", "/api/v1/components/ChatInput/source")
    view.status.should eq(200)
    view.json["runtime"].as_s.should eq("builtin")

    forked = sec_post("/api/v1/components/ChatInput/fork", "{}")
    forked.status_code.should eq(201)
  end

  it "compiles and runs a pure wasm component when the toolchain is present" do
    unless ENV["WASI_SDK_PATH"]?
      puts "(skipped: WASI_SDK_PATH not set)"
      next
    end

    response = sec_post("/api/v1/custom-components/invoke", %({
      "runtime": "wasm",
      "source": "require \\"json\\"\\nraw = STDIN.gets_to_end\\nreq = JSON.parse(raw)\\ntext = req[\\"fields\\"][\\"text\\"].as_s\\nSTDOUT << JSON::Any.new({\\"value\\" => JSON::Any.new(text.upcase)}).to_json\\nSTDOUT.flush\\n",
      "payload": {"fields": {"text": "hello wasm"}}
    }))
    response.status_code.should eq(200)
    JSON.parse(response.body)["result"]["value"].as_s.should eq("HELLO WASM")
  end

  it "compiles and runs a native helper component" do
    source = <<-CRYSTAL
      require "json"
      request = JSON.parse(STDIN.gets_to_end)
      text = request["fields"]["text"].as_s
      STDOUT << JSON::Any.new({"value" => JSON::Any.new(text.reverse)}).to_json
      STDOUT.flush
      CRYSTAL
    response = sec_post("/api/v1/custom-components/invoke", {
      "runtime" => "native",
      "source"  => source,
      "payload" => {"fields" => {"text" => "abc"}},
    }.to_json)
    response.status_code.should eq(200)
    JSON.parse(response.body)["result"]["value"].as_s.should eq("cba")
  end

  it "blocks custom surfaces when disabled" do
    # The guard reads Server.config (a value struct); verify its logic by
    # pointing the server at a disabled configuration.
    disabled = Crysflow::Config.new(env: "test", database_url: ":memory:",
      allow_custom_components: false)
    Crysflow::Server.configure(disabled)
    expect_raises(Crysflow::ForbiddenError, /disabled/) do
      Crysflow::CustomRoutes.guard_custom_allowed!
    end
    configure_test_app # restore the enabled test configuration
  end

  it "records runs and vertices for the monitor endpoints" do
    run = sec_post("/api/v1/run/echo-flow-id", "{}")
    run.status_code.should eq(200)
    run_id = JSON.parse(run.body)["run_id"].as_s

    listed = json_request("GET", "/api/v1/runs?flow_id=echo-flow-id&status=success")
    listed.json["runs"].as_a.map { |r| r["id"].as_s }.should contain(run_id)

    detail = json_request("GET", "/api/v1/runs/#{run_id}")
    detail.status.should eq(200)
    detail.json["status"].as_s.should eq("success")
    vertex_ids = detail.json["vertices"].as_a.map { |v| v["vertex_id"].as_s }
    vertex_ids.should contain("ChatInput-1")
    vertex_ids.should contain("ChatOutput-1")
  end
end
