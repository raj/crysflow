require "../spec_helper"
require "../support/stub_components"

describe Crysflow::Engine::Executor do
  it "runs a linear chain source -> transform -> sink" do
    recorder = StubRecorder.new
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [ex_field("text", value: JSON::Any.new("hello"))],
        outputs: [ex_output("out")]),
      ex_node("StubTransform-1", "StubTransform",
        fields: [ex_field("prefix"), ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [
      ex_edge("StubSource-1", "StubTransform-1"),
      ex_edge("StubTransform-1", "StubSink-1"),
    ])

    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    # prefix tweak comes from the field value below via a second node variant:
    flow.graph.node("StubTransform-1").not_nil!.fields["prefix"] =
      Crysflow::Flow::Field.new(name: "prefix", value: JSON::Any.new(">>"))

    result = Crysflow::Engine::Executor.execute(flow, stub_registry(recorder), context) { |_| }
    result.outputs["StubSink-1"].as_s.should eq(">>hello")
    recorder.count("source").should eq(1)
    recorder.count("transform").should eq(1)
    recorder.count("sink").should eq(1)
  end

  it "fans out and fans in, grouping list inputs in edge order" do
    recorder = StubRecorder.new
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [ex_field("text", value: JSON::Any.new("x"))],
        outputs: [ex_output("out")]),
      ex_node("StubTransform-B", "StubTransform",
        fields: [ex_field("prefix", value: JSON::Any.new("B:")), ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
      ex_node("StubTransform-C", "StubTransform",
        fields: [ex_field("suffix", value: JSON::Any.new(":C")), ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"], list: true)],
        outputs: [ex_output("out")]),
    ], [
      ex_edge("StubSource-1", "StubTransform-B"),
      ex_edge("StubSource-1", "StubTransform-C"),
      ex_edge("StubTransform-B", "StubSink-1"),
      ex_edge("StubTransform-C", "StubSink-1"),
    ])

    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    Crysflow::Engine::Executor.execute(flow, stub_registry(recorder), context) { |_| }
    recorder.received.map(&.as_s).should eq(["B:x", "x:C"])
    recorder.count("source").should eq(1)
  end

  it "runs independent vertices concurrently" do
    slow = ->(id : String) {
      ex_node(id, "StubSlow",
        fields: [ex_field("sleep_ms", "int", value: JSON::Any.new(150))],
        outputs: [ex_output("out")])
    }
    flow = ex_flow([
      slow.call("StubSlow-1"),
      slow.call("StubSlow-2"),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"], list: true)],
        outputs: [ex_output("out")]),
    ], [
      ex_edge("StubSlow-1", "StubSink-1"),
      ex_edge("StubSlow-2", "StubSink-1"),
    ])

    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    started = Time.monotonic
    Crysflow::Engine::Executor.execute(flow, stub_registry, context) { |_| }
    elapsed = Time.monotonic - started
    # Sequential would take >= 300ms; concurrent branches take ~150ms.
    (elapsed < 260.milliseconds).should be_true
  end

  it "emits run_started first, tokens in order, and run_completed last" do
    flow = ex_flow([
      ex_node("StubToken-1", "StubToken", outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [ex_edge("StubToken-1", "StubSink-1")])

    events = [] of Crysflow::Engine::RunEvent
    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    Crysflow::Engine::Executor.execute(flow, stub_registry, context) { |ev| events << ev }

    events.first.kind.should eq(Crysflow::Engine::RunEvent::Kind::RunStarted)
    events.last.kind.should eq(Crysflow::Engine::RunEvent::Kind::RunCompleted)
    tokens = events.select { |e| e.kind.token? }.map { |e| e.data["delta"].as_s }
    tokens.should eq(["Hel", "lo"])
    events.count { |e| e.kind.run_completed? }.should eq(1)
  end

  it "stops at the first vertex error with exactly one run_failed" do
    recorder = StubRecorder.new
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [ex_field("text", value: JSON::Any.new("x"))],
        outputs: [ex_output("out")]),
      ex_node("StubFailing-1", "StubFailing",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [
      ex_edge("StubSource-1", "StubFailing-1"),
      ex_edge("StubFailing-1", "StubSink-1"),
    ])

    events = [] of Crysflow::Engine::RunEvent
    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    ex = expect_raises(Crysflow::UpstreamError, /boom/) do
      Crysflow::Engine::Executor.execute(flow, stub_registry(recorder), context) { |ev| events << ev }
    end
    ex.details["vertex_id"].as_s.should eq("StubFailing-1")
    events.count { |e| e.kind.run_failed? }.should eq(1)
    events.count { |e| e.kind.run_completed? }.should eq(0)
    recorder.count("sink").should eq(0)
  end

  it "cancels promptly when the context is cancelled mid-run" do
    flow = ex_flow([
      ex_node("StubSlow-1", "StubSlow",
        fields: [ex_field("sleep_ms", "int", value: JSON::Any.new(500))],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [ex_edge("StubSlow-1", "StubSink-1")])

    events = [] of Crysflow::Engine::RunEvent
    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    outcome = Channel(Exception?).new(1)
    spawn do
      begin
        Crysflow::Engine::Executor.execute(flow, stub_registry, context) { |ev| events << ev }
        outcome.send(nil)
      rescue ex
        outcome.send(ex)
      end
    end

    sleep 30.milliseconds
    context.cancel
    error = outcome.receive
    error.should be_a(Crysflow::Engine::CancelledError)
    events.count { |e| e.kind.run_cancelled? }.should eq(1)
    events.count { |e| e.kind.run_failed? }.should eq(0)
  end

  it "times out a slow vertex and fails the run" do
    flow = ex_flow([
      ex_node("StubSlow-1", "StubSlow",
        fields: [ex_field("sleep_ms", "int", value: JSON::Any.new(300))],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [ex_edge("StubSlow-1", "StubSink-1")])

    events = [] of Crysflow::Engine::RunEvent
    context = Crysflow::Engine::RunContext.new(flow_id: "f1", timeout: 50.milliseconds)
    expect_raises(Crysflow::UpstreamError, /timed out/) do
      Crysflow::Engine::Executor.execute(flow, stub_registry, context) { |ev| events << ev }
    end
    events.count { |e| e.kind.run_failed? }.should eq(1)
  end

  it "validates before running anything (cycle rejected, no component executed)" do
    recorder = StubRecorder.new
    a = ex_node("StubSource-a", "StubSource",
      fields: [ex_field("input_value", "other", input_types: ["Message"])],
      outputs: [ex_output("out")])
    b = ex_node("StubSink-b", "StubSink",
      fields: [ex_field("input_value", "other", input_types: ["Message"])],
      outputs: [ex_output("out")])
    flow = ex_flow([a, b], [
      ex_edge("StubSource-a", "StubSink-b"),
      ex_edge("StubSink-b", "StubSource-a"),
    ])

    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    expect_raises(Crysflow::ValidationError, /cycle/) do
      Crysflow::Engine::Executor.execute(flow, stub_registry(recorder), context) { |_| }
    end
    recorder.count("source").should eq(0)
  end

  it "resolves global variables and fails clearly when one is missing" do
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [Crysflow::Flow::Field.new(name: "text", type: "secret", global_variable: "GREETING")],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [ex_edge("StubSource-1", "StubSink-1")])

    missing = Crysflow::Engine::RunContext.new(flow_id: "f1")
    expect_raises(Crysflow::UpstreamError, /GREETING/) do
      Crysflow::Engine::Executor.execute(flow, stub_registry, missing) { |_| }
    end

    present = Crysflow::Engine::RunContext.new(flow_id: "f1", variables: {"GREETING" => "hi there"})
    result = Crysflow::Engine::Executor.execute(flow, stub_registry, present) { |_| }
    result.outputs["StubSink-1"].as_s.should eq("hi there")
  end

  it "applies tweaks through the context" do
    flow = ex_flow([
      ex_node("StubSource-1", "StubSource",
        fields: [ex_field("text", value: JSON::Any.new("original"))],
        outputs: [ex_output("out")]),
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [ex_edge("StubSource-1", "StubSink-1")])

    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    context.tweak_overrides = Crysflow::Engine::Tweaks.prepare(flow.graph, {
      "StubSource-1" => JSON::Any.new({"text" => JSON::Any.new("tweaked")}),
    })
    result = Crysflow::Engine::Executor.execute(flow, stub_registry, context) { |_| }
    result.outputs["StubSink-1"].as_s.should eq("tweaked")
  end

  it "serves frozen vertices from the cache without re-executing" do
    recorder = StubRecorder.new
    source = ex_node("StubSource-1", "StubSource",
      fields: [ex_field("text", value: JSON::Any.new("frozen-text"))],
      outputs: [ex_output("out")])
    source.frozen = true
    flow = ex_flow([
      source,
      ex_node("StubSink-1", "StubSink",
        fields: [ex_field("input_value", "other", input_types: ["Message"])],
        outputs: [ex_output("out")]),
    ], [ex_edge("StubSource-1", "StubSink-1")])

    cache = Crysflow::Engine::FreezeCache.new
    context = Crysflow::Engine::RunContext.new(flow_id: "f1")
    context.freeze_cache = cache

    events = [] of Crysflow::Engine::RunEvent
    first = Crysflow::Engine::Executor.execute(flow, stub_registry(recorder), context) { |ev| events << ev }
    first.outputs["StubSink-1"].as_s.should eq("frozen-text")
    recorder.count("source").should eq(1)

    events.clear
    second = Crysflow::Engine::Executor.execute(flow, stub_registry(recorder), context) { |ev| events << ev }
    second.outputs["StubSink-1"].as_s.should eq("frozen-text")
    recorder.count("source").should eq(1)
    completed = events.select { |e| e.kind.vertex_completed? && e.vertex_id == "StubSource-1" }
    completed.size.should eq(1)
    completed[0].data["frozen"].as_bool?.should be_true
  end
end
