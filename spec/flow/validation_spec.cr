require "../spec_helper"

def stub_field(
  name : String,
  type : String = "str",
  required : Bool = false,
  value : JSON::Any? = nil,
  input_types : Array(String)? = nil,
  list : Bool = false,
) : Crysflow::Flow::Field
  Crysflow::Flow::Field.new(
    name: name, type: type, input_types: input_types,
    value: value, required: required, list: list)
end

def stub_node(
  id : String,
  type : String = "Stub",
  fields : Array(Crysflow::Flow::Field) = [] of Crysflow::Flow::Field,
  outputs : Array(Crysflow::Flow::Output) = [] of Crysflow::Flow::Output,
) : Crysflow::Flow::Node
  Crysflow::Flow::Node.new(
    id: id, type: type, display_name: type,
    fields: fields.index_by(&.name), field_order: fields.map(&.name), outputs: outputs)
end

def stub_output(name : String, types : Array(String)) : Crysflow::Flow::Output
  Crysflow::Flow::Output.new(name: name, types: types)
end

def stub_edge(
  source : String, source_name : String, source_types : Array(String),
  target : String, field_name : String, target_types : Array(String),
  kind : String = "other",
) : Crysflow::Flow::Edge
  Crysflow::Flow::Edge.new(
    source: source, target: target,
    source_handle: Crysflow::Flow::Handle.new(source, source_name, source_types, "Stub"),
    target_handle: Crysflow::Flow::Handle.new(target, field_name, target_types, kind))
end

def flow_with_nodes(
  nodes : Array(Crysflow::Flow::Node),
  edges : Array(Crysflow::Flow::Edge) = [] of Crysflow::Flow::Edge,
) : Crysflow::Flow::Flow
  Crysflow::Flow::Flow.new(name: "test",
    graph: Crysflow::Flow::Graph.new(nodes: nodes, edges: edges))
end

describe Crysflow::Flow::Validator do
  it "accepts the Simple Agent example against a matching registry" do
    flow = Crysflow::Flow::Flow.from_json(File.read("examples/flows/simple-agent.flow.json"))
    known = flow.graph.nodes.map(&.type).to_set
    issues = Crysflow::Flow::Validator.validate(flow, known)
    issues.select(&.error?).map(&.code).should be_empty
  end

  it "reports unknown_component only when a registry is provided" do
    flow = flow_with_nodes([stub_node("Mystery-1", "Mystery")])
    Crysflow::Flow::Validator.validate(flow).map(&.code).includes?("unknown_component").should be_false
    issues = Crysflow::Flow::Validator.validate(flow, Set{"Stub"})
    issues.map(&.code).should eq(["unknown_component"])
  end

  it "reports dangling_edge and unknown_port" do
    a = stub_node("Stub-a", outputs: [stub_output("out", ["Message"])])
    b = stub_node("Stub-b", fields: [stub_field("input_value", "other", input_types: ["Message"])])

    dangling = flow_with_nodes([a, b], [stub_edge("Stub-ghost", "out", ["Message"], "Stub-b", "input_value", ["Message"])])
    Crysflow::Flow::Validator.validate(dangling).map(&.code).should contain("dangling_edge")

    bad_port = flow_with_nodes([a, b], [stub_edge("Stub-a", "nope", ["Message"], "Stub-b", "input_value", ["Message"])])
    Crysflow::Flow::Validator.validate(bad_port).map(&.code).should contain("unknown_port")

    bad_field = flow_with_nodes([a, b], [stub_edge("Stub-a", "out", ["Message"], "Stub-b", "nope", ["Message"])])
    Crysflow::Flow::Validator.validate(bad_field).map(&.code).should contain("unknown_port")
  end

  it "reports incompatible_types and accepts matching ones" do
    a = stub_node("Stub-a", outputs: [stub_output("out", ["Tool"])])
    b = stub_node("Stub-b", fields: [stub_field("input_value", "other", input_types: ["Message"])])

    bad = flow_with_nodes([a, b], [stub_edge("Stub-a", "out", ["Tool"], "Stub-b", "input_value", ["Message"])])
    Crysflow::Flow::Validator.validate(bad).map(&.code).should contain("incompatible_types")

    good = flow_with_nodes([a, b], [stub_edge("Stub-a", "out", ["Message"], "Stub-b", "input_value", ["Message"])])
    Crysflow::Flow::Validator.validate(good).map(&.code).includes?("incompatible_types").should be_false
  end

  it "reports required_missing unless filled, connected, or sourced from a global variable" do
    needy = stub_node("Stub-a", fields: [stub_field("model_name", "str", required: true)])
    Crysflow::Flow::Validator.validate(flow_with_nodes([needy])).map(&.code).should contain("required_missing")

    filled = stub_node("Stub-a", fields: [stub_field("model_name", "str", required: true, value: JSON::Any.new("x"))])
    Crysflow::Flow::Validator.validate(flow_with_nodes([filled])).map(&.code).includes?("required_missing").should be_false

    secret = stub_node("Stub-a", fields: [Crysflow::Flow::Field.new(name: "api_key", type: "secret", required: true, global_variable: "KEY")])
    Crysflow::Flow::Validator.validate(flow_with_nodes([secret])).map(&.code).includes?("required_missing").should be_false

    src = stub_node("Stub-s", outputs: [stub_output("out", ["Message"])])
    connected = stub_node("Stub-a", fields: [stub_field("model_name", "other", required: true, input_types: ["Message"])])
    wired = flow_with_nodes([src, connected], [stub_edge("Stub-s", "out", ["Message"], "Stub-a", "model_name", ["Message"])])
    Crysflow::Flow::Validator.validate(wired).map(&.code).includes?("required_missing").should be_false
  end

  it "reports multiple_inputs for a non-list field fed twice" do
    a = stub_node("Stub-a", outputs: [stub_output("out", ["Message"])])
    b = stub_node("Stub-b", outputs: [stub_output("out", ["Message"])])
    target = stub_node("Stub-t", fields: [stub_field("input_value", "other", input_types: ["Message"])])
    flow = flow_with_nodes([a, b, target], [
      stub_edge("Stub-a", "out", ["Message"], "Stub-t", "input_value", ["Message"]),
      stub_edge("Stub-b", "out", ["Message"], "Stub-t", "input_value", ["Message"]),
    ])
    Crysflow::Flow::Validator.validate(flow).map(&.code).should contain("multiple_inputs")

    list_target = stub_node("Stub-t", fields: [stub_field("input_value", "other", input_types: ["Message"], list: true)])
    flow2 = flow_with_nodes([a, b, list_target], [
      stub_edge("Stub-a", "out", ["Message"], "Stub-t", "input_value", ["Message"]),
      stub_edge("Stub-b", "out", ["Message"], "Stub-t", "input_value", ["Message"]),
    ])
    Crysflow::Flow::Validator.validate(flow2).map(&.code).includes?("multiple_inputs").should be_false
  end

  it "reports cycles once" do
    a = stub_node("Stub-a", outputs: [stub_output("out", ["Message"])],
      fields: [stub_field("input_value", "other", input_types: ["Message"])])
    b = stub_node("Stub-b", outputs: [stub_output("out", ["Message"])],
      fields: [stub_field("input_value", "other", input_types: ["Message"])])
    flow = flow_with_nodes([a, b], [
      stub_edge("Stub-a", "out", ["Message"], "Stub-b", "input_value", ["Message"]),
      stub_edge("Stub-b", "out", ["Message"], "Stub-a", "input_value", ["Message"]),
    ])
    issues = Crysflow::Flow::Validator.validate(flow)
    issues.select { |i| i.code == "cycle" }.size.should eq(1)
  end

  it "warns on missing global variables and on an empty flow" do
    secret = stub_node("Stub-a", fields: [Crysflow::Flow::Field.new(name: "api_key", type: "secret", global_variable: "NOPE")])
    issues = Crysflow::Flow::Validator.validate(flow_with_nodes([secret]), known_variables: Set{"OTHER"})
    issues.map(&.code).should contain("global_variable_missing")
    issues.find { |i| i.code == "global_variable_missing" }.not_nil!.severity.should eq(Crysflow::Flow::Issue::Severity::Warning)

    Crysflow::Flow::Validator.validate(flow_with_nodes([] of Crysflow::Flow::Node)).map(&.code).should contain("no_entrypoint")
  end

  it "validate! raises a typed ValidationError carrying the issues" do
    flow = flow_with_nodes([stub_node("Stub-a", fields: [stub_field("model_name", "str", required: true)])])
    ex = expect_raises(Crysflow::ValidationError, /required_missing/) do
      Crysflow::Flow::Validator.validate!(flow)
    end
    ex.status.should eq(422)
    ex.details["issues"].as_a[0]["code"].as_s.should eq("required_missing")
  end
end
