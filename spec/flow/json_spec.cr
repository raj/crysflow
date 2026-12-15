require "../spec_helper"

describe Crysflow::Flow do
  flow_path = "examples/flows/simple-agent.flow.json"

  it "parses the Simple Agent example" do
    flow = Crysflow::Flow::Flow.from_json(File.read(flow_path))
    flow.name.should eq("Simple Agent (OpenRouter)")
    flow.crysflow_version.should eq("1.0")
    flow.flow_type.should eq("agent")
    flow.tags.should eq(["agent", "openrouter"])
    flow.graph.nodes.size.should eq(6)
    flow.graph.edges.size.should eq(5)
    flow.graph.notes.should be_empty
    flow.graph.viewport.zoom.should eq(0.9)
  end

  it "exposes nodes, fields, outputs and edges" do
    flow = Crysflow::Flow::Flow.from_json(File.read(flow_path))

    agent = flow.graph.node("Agent-Agent1").not_nil!
    agent.type.should eq("Agent")
    agent.field("llm").not_nil!.input_types.should eq(["LanguageModel"])
    agent.field("tools").not_nil!.list.should be_true
    agent.field("max_iterations").not_nil!.value.not_nil!.as_i.should eq(10)
    agent.output("message").not_nil!.method.should eq("agent_response")

    llm = flow.graph.node("OpenAICompatibleModel-XyZ9").not_nil!
    llm.output("language_model").not_nil!.group_outputs.should be_true
    llm.output("model_response").not_nil!.types.should eq(["Message"])
    api_key = llm.field("api_key").not_nil!
    api_key.type.should eq("secret")
    api_key.global_variable.should eq("OPENROUTER_API_KEY")

    calc = flow.graph.node("Calculator-Calc1").not_nil!
    calc.tool_mode.should be_true

    flow.graph.incoming("Agent-Agent1").size.should eq(4)
    flow.graph.outgoing("ChatInput-A1b2C3").map(&.target).should eq(["Agent-Agent1"])
  end

  it "round-trips through to_json without losing known shape" do
    flow = Crysflow::Flow::Flow.from_json(File.read(flow_path))
    again = Crysflow::Flow::Flow.from_json(flow.to_json)

    again.name.should eq(flow.name)
    again.graph.nodes.map(&.id).should eq(flow.graph.nodes.map(&.id))
    again.graph.edges.map(&.id).should eq(flow.graph.edges.map(&.id))

    agent = again.graph.node("Agent-Agent1").not_nil!
    agent.field("llm").not_nil!.input_types.should eq(["LanguageModel"])
    llm = again.graph.node("OpenAICompatibleModel-XyZ9").not_nil!
    llm.field("api_key").not_nil!.global_variable.should eq("OPENROUTER_API_KEY")
  end

  it "keeps structured and œ-encoded edge handles consistent after round-trip" do
    flow = Crysflow::Flow::Flow.from_json(File.read(flow_path))
    obj = flow.to_json_object
    edges = obj["data"]["edges"].as_a
    edges.each do |edge|
      decoded = JSON.parse(edge["sourceHandle"].as_s.gsub("œ", "\""))
      decoded.should eq(edge["data"]["sourceHandle"])
      decoded_target = JSON.parse(edge["targetHandle"].as_s.gsub("œ", "\""))
      decoded_target.should eq(edge["data"]["targetHandle"])
    end
  end

  it "preserves unknown top-level keys" do
    raw = JSON.parse(File.read(flow_path)).as_h
    raw["custom_future_key"] = JSON::Any.new("keepme")
    flow = Crysflow::Flow::Flow.from_json(JSON::Any.new(raw))
    flow.extra["custom_future_key"].as_s.should eq("keepme")
    flow.to_json_object["custom_future_key"].as_s.should eq("keepme")
  end

  it "raises ValidationError on a missing name or unsupported node type" do
    expect_raises(Crysflow::ValidationError, /name is required/) do
      Crysflow::Flow::Flow.from_json(%({"data":{"nodes":[],"edges":[]}}))
    end
    expect_raises(Crysflow::ValidationError, /unsupported node type/) do
      Crysflow::Flow::Flow.from_json(%({"name":"x","data":{"nodes":[{"id":"a-1","type":"weirdNode","position":{"x":0,"y":0},"data":{}}],"edges":[]}}))
    end
  end

  it "defaults the viewport when absent" do
    flow = Crysflow::Flow::Flow.from_json(%({"name":"x","data":{"nodes":[],"edges":[]}}))
    flow.graph.viewport.zoom.should eq(1.0)
  end
end

describe Crysflow::Flow::PortType do
  it "maps names both ways" do
    Crysflow::Flow::PortType::Message.to_s.should eq("Message")
    Crysflow::Flow::PortType.from_s("LanguageModel").should eq(Crysflow::Flow::PortType::LanguageModel)
    Crysflow::Flow::PortType.from_s("JSON").should eq(Crysflow::Flow::PortType::Json)
    Crysflow::Flow::PortType.from_s("other").should eq(Crysflow::Flow::PortType::Other)
    expect_raises(Crysflow::ValidationError, /unknown port type/) do
      Crysflow::Flow::PortType.from_s("Nope")
    end
  end
end
