require "../spec_helper"
require "../support/app"

@[Crysflow::Components::Component]
class DslStubComponent < Crysflow::Components::Base
  Crysflow::Components.register_component

  def self.definition : Crysflow::Components::Definition
    Crysflow::Components::DSL.definition(
      name: "DslStub",
      display_name: "DSL Stub",
      description: "Stub component defined through the DSL.",
      icon: "FlaskConical",
      category: "Testing",
      base_classes: ["Message"],
      params: [
        Crysflow::Components::DSL.param("text", widget: "StrInput", type: "str",
          default: JSON::Any.new("hi"), required: true, info: "Text to emit."),
        Crysflow::Components::DSL.param("api_key", widget: "SecretInput", type: "secret",
          password: true, global_variable: "STUB_KEY"),
        Crysflow::Components::DSL.handle("input_value", ["Message"]),
      ],
      outputs: [
        Crysflow::Components::DSL.output("message", "__output_message", ["Message"]),
      ],
      module_path: "Crysflow::Components::DslStubComponent",
    )
  end

  Crysflow::Components.outputs_handler("message")

  def __output_message(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    sink.call(JSON::Any.new({"delta" => JSON::Any.new(inputs.field_str("text"))}))
    Crysflow::Engine::PortValue.new("Message", JSON::Any.new(inputs.field_str("text")))
  end
end

describe Crysflow::Components::DSL do
  it "builds the flow-JSON snapshot shape" do
    definition = DslStubComponent.definition
    snapshot = definition.to_flow_json
    snapshot["name"].as_s.should eq("DslStub")
    snapshot["display_name"].as_s.should eq("DSL Stub")
    snapshot["base_classes"][0].as_s.should eq("Message")
    snapshot["field_order"].as_a.map(&.as_s).should eq(["text", "api_key", "input_value"])

    template = snapshot["template"].as_h
    template["_type"].as_s.should eq("Component")
    template["text"]["_input_type"].as_s.should eq("StrInput")
    template["text"]["value"].as_s.should eq("hi")
    template["api_key"]["_input_type"].as_s.should eq("SecretInput")
    template["api_key"]["global_variable"].as_s.should eq("STUB_KEY")
    template["input_value"]["_input_type"].as_s.should eq("HandleInput")
    template["input_value"]["input_types"].as_a.map(&.as_s).should eq(["Message"])

    outputs = snapshot["outputs"].as_a
    outputs.size.should eq(1)
    outputs[0]["name"].as_s.should eq("message")
    outputs[0]["types"].as_a.map(&.as_s).should eq(["Message"])
  end
end

describe Crysflow::Components::Registry do
  it "registers annotated components via register!" do
    Crysflow::Components::Registry.clear
    DslStubComponent.register!
    definition = Crysflow::Components::Registry.get("DslStub")
    definition.should_not be_nil
    definition.not_nil!.display_name.should eq("DSL Stub")
    Crysflow::Components::Registry.factory("DslStub").not_nil!.call
      .should be_a(DslStubComponent)
  end

  it "lists by category sorted" do
    categories = Crysflow::Components::Registry.by_category
    categories["Testing"].map(&.name).should contain("DslStub")
  end

  it "dispatches execute to the named output method and relays the sink" do
    component = DslStubComponent.new
    context = Crysflow::Engine::RunContext.new(flow_id: "f")
    inputs = Crysflow::Engine::Inputs.new(context, fields: {"text" => JSON::Any.new("yo")})
    deltas = [] of String
    value = component.execute(inputs, "message", ->(json : JSON::Any) { deltas << json["delta"].as_s })
    value.to_json_value.as_s.should eq("yo")
    deltas.should eq(["yo"])
  end

  it "raises a clear error for unknown outputs" do
    component = DslStubComponent.new
    context = Crysflow::Engine::RunContext.new(flow_id: "f")
    inputs = Crysflow::Engine::Inputs.new(context)
    expect_raises(Crysflow::UpstreamError, /no output "nope"/) do
      component.execute(inputs, "nope", ->(_json : JSON::Any) { })
    end
  end
end

describe "components routes" do
  before_all do
    configure_test_app
  end

  it "GET /api/v1/components lists definitions with categories" do
    Crysflow::Components::Registry.clear
    DslStubComponent.register!
    response = json_request("GET", "/api/v1/components")
    response.status.should eq(200)
    names = response.json["components"].as_a.map { |c| c["name"].as_s }
    names.should contain("DslStub")
    response.json["categories"]["Testing"].as_a.map { |c| c["name"].as_s }.should contain("DslStub")
  end

  it "GET /api/v1/components/:type returns one definition or 404" do
    Crysflow::Components::Registry.clear
    DslStubComponent.register!
    response = json_request("GET", "/api/v1/components/DslStub")
    response.status.should eq(200)
    response.json["display_name"].as_s.should eq("DSL Stub")

    missing = json_request("GET", "/api/v1/components/Nope")
    missing.status.should eq(404)
    missing.json["error"]["type"].as_s.should eq("not_found")
  end
end
