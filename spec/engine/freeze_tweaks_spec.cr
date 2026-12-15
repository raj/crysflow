require "../spec_helper"
require "../support/stub_components"

describe Crysflow::Engine::Tweaks do
  it "parses the tweaks envelope" do
    parsed = Crysflow::Engine::Tweaks.parse(JSON.parse(%({"Node-1": {"text": "hi"}})))
    parsed["Node-1"]["text"].as_s.should eq("hi")
    Crysflow::Engine::Tweaks.parse(nil).should be_empty
    expect_raises(Crysflow::ValidationError, /must be a JSON object/) do
      Crysflow::Engine::Tweaks.parse(JSON::Any.new([JSON::Any.new(1)]))
    end
  end

  it "validates node ids and field names (typo protection)" do
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [ex_field("text", value: JSON::Any.new("x"))],
        outputs: [ex_output("out")]),
    ])

    ok = Crysflow::Engine::Tweaks.prepare(flow.graph, {
      "StubSource-1" => JSON::Any.new({"text" => JSON::Any.new("y")}),
    })
    ok["StubSource-1"]["text"].as_s.should eq("y")

    expect_raises(Crysflow::ValidationError, /unknown node/) do
      Crysflow::Engine::Tweaks.prepare(flow.graph, {
        "Nope-9" => JSON::Any.new({"text" => JSON::Any.new("y")}),
      })
    end
    expect_raises(Crysflow::ValidationError, /unknown field/) do
      Crysflow::Engine::Tweaks.prepare(flow.graph, {
        "StubSource-1" => JSON::Any.new({"textt" => JSON::Any.new("y")}),
      })
    end
  end

  it "ignores secret overrides bound to a global variable and warns" do
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [Crysflow::Flow::Field.new(name: "api_key", type: "secret", global_variable: "KEY")],
        outputs: [ex_output("out")]),
    ])
    warnings = [] of Crysflow::Engine::Tweaks::Warning
    prepared = Crysflow::Engine::Tweaks.prepare(flow.graph, {
      "StubSource-1" => JSON::Any.new({"api_key" => JSON::Any.new("literal")}),
    }, warnings)
    prepared["StubSource-1"].should be_empty
    warnings.size.should eq(1)
    warnings[0].message.includes?("global variable").should be_true
  end

  it "applies plain and dot-path overrides onto resolved fields" do
    fields = {
      "text"   => JSON::Any.new("old"),
      "config" => JSON::Any.new({"temperature" => JSON::Any.new(0.5)}),
    }
    Crysflow::Engine::Tweaks.apply("Node-1", fields, {
      "text"               => JSON::Any.new("new"),
      "config.temperature" => JSON::Any.new(0.9),
      "config.nested.deep" => JSON::Any.new("x"),
    })
    fields["text"].as_s.should eq("new")
    fields["config"]["temperature"].as_f.should eq(0.9)
    fields["config"]["nested"]["deep"].as_s.should eq("x")
  end
end

describe Crysflow::Engine::Freeze do
  it "freezes a node when any upstream node is frozen (transitively)" do
    source = ex_node("Source-1", "StubSource", outputs: [ex_output("out")])
    mid = ex_node("Mid-1", "StubTransform",
      fields: [ex_field("input_value", "other", input_types: ["Message"])],
      outputs: [ex_output("out")])
    sink = ex_node("Sink-1", "StubSink",
      fields: [ex_field("input_value", "other", input_types: ["Message"])],
      outputs: [ex_output("out")])
    flow = ex_flow([source, mid, sink], [
      ex_edge("Source-1", "Mid-1"),
      ex_edge("Mid-1", "Sink-1"),
    ])
    graph = flow.graph

    Crysflow::Engine::Freeze.effective?(sink, graph).should be_false

    source.frozen = true
    Crysflow::Engine::Freeze.effective?(mid, graph).should be_true
    Crysflow::Engine::Freeze.effective?(sink, graph).should be_true
  end

  it "busts the cache when inputs or the definition change" do
    cache = Crysflow::Engine::FreezeCache.new
    node = ex_node("StubSource-1", "StubSource",
      fields: [ex_field("text", value: JSON::Any.new("a"))],
      outputs: [ex_output("out")])
    context = Crysflow::Engine::RunContext.new(flow_id: "f")
    inputs_a = Crysflow::Engine::Inputs.new(context, fields: {"text" => JSON::Any.new("a")})
    inputs_b = Crysflow::Engine::Inputs.new(context, fields: {"text" => JSON::Any.new("b")})

    key_a = cache.key_for("f", node, inputs_a)
    cache.store(key_a, Crysflow::Engine::PortValue.new("Message", JSON::Any.new("cached-a")))
    cache.fetch(key_a).not_nil!.to_json_value.as_s.should eq("cached-a")

    key_b = cache.key_for("f", node, inputs_b)
    key_b.should_not eq(key_a)
    cache.fetch(key_b).should be_nil

    changed = ex_node("StubSource-1", "StubSource",
      fields: [ex_field("text", value: JSON::Any.new("changed"))],
      outputs: [ex_output("out")])
    cache.key_for("f", changed, inputs_a).should_not eq(key_a)
  end
end
