require "../spec_helper"

describe Crysflow::Engine::RunEvent do
  it "serializes every kind to its documented wire name" do
    {
      Crysflow::Engine::RunEvent::Kind::RunStarted      => "run_started",
      Crysflow::Engine::RunEvent::Kind::VertexStarted   => "vertex_started",
      Crysflow::Engine::RunEvent::Kind::Token           => "token",
      Crysflow::Engine::RunEvent::Kind::ToolCall        => "tool_call",
      Crysflow::Engine::RunEvent::Kind::ToolResult      => "tool_result",
      Crysflow::Engine::RunEvent::Kind::VertexCompleted => "vertex_completed",
      Crysflow::Engine::RunEvent::Kind::RunCompleted    => "run_completed",
      Crysflow::Engine::RunEvent::Kind::RunFailed       => "run_failed",
      Crysflow::Engine::RunEvent::Kind::RunCancelled    => "run_cancelled",
    }.each do |kind, wire|
      event = Crysflow::Engine::RunEvent.new(kind, "run-1", vertex_id: "Node-1")
      parsed = JSON.parse(event.to_json)
      parsed["kind"].as_s.should eq(wire)
      parsed["run_id"].as_s.should eq("run-1")
      parsed["vertex_id"].as_s.should eq("Node-1")
      parsed["ts"].as_s.should_not be_empty
    end
  end

  it "omits vertex_id on run-level events and preserves data verbatim" do
    data = {"custom_future_key" => JSON::Any.new(42)}
    event = Crysflow::Engine::RunEvent.new(
      Crysflow::Engine::RunEvent::Kind::RunStarted, "run-1",
      data: JSON::Any.new(data))
    parsed = JSON.parse(event.to_json)
    parsed.as_h.has_key?("vertex_id").should be_false
    parsed["data"]["custom_future_key"].as_i.should eq(42)
  end

  it "formats the SSE line" do
    event = Crysflow::Engine::RunEvent.new(
      Crysflow::Engine::RunEvent::Kind::Token, "run-1", vertex_id: "LLM-1",
      data: Crysflow::Engine::RunEvent.obj({"delta" => JSON::Any.new("Hel")}))
    sse = event.to_sse
    sse.starts_with?("data: ").should be_true
    sse.ends_with?("\n\n").should be_true
    JSON.parse(sse[6..-3])["data"]["delta"].as_s.should eq("Hel")
  end
end

describe Crysflow::Engine::RunContext do
  it "defaults run_id and keeps the given ids/session" do
    ctx = Crysflow::Engine::RunContext.new(flow_id: "flow-1", session_id: "s1")
    ctx.run_id.should_not be_empty
    ctx.flow_id.should eq("flow-1")
    ctx.session_id.should eq("s1")
    ctx.cancelled?.should be_false
    ctx.remaining.should be_nil
    ctx.langchain_config.timeout.should be_nil
  end

  it "cancels idempotently and closes the cancel channel" do
    ctx = Crysflow::Engine::RunContext.new(flow_id: "f")
    ctx.cancel
    ctx.cancelled?.should be_true
    ctx.cancel
    expect_raises(Channel::ClosedError) { ctx.cancel_channel.receive }
  end

  it "exposes deadline remaining and propagates the timeout to langchain.cr" do
    ctx = Crysflow::Engine::RunContext.new(flow_id: "f", timeout: 5.minutes)
    ctx.langchain_config.timeout.should eq(5.minutes)
    remaining = ctx.remaining.not_nil!
    (remaining > 4.minutes && remaining <= 5.minutes).should be_true
    ctx.expired?.should be_false

    expired = Crysflow::Engine::RunContext.new(flow_id: "f", timeout: -1.second)
    expired.remaining.should eq(0.seconds)
    expired.expired?.should be_true
  end
end

describe Crysflow::Engine::PortValue do
  it "projects JSON values verbatim and messages to their JSON form" do
    json_value = Crysflow::Engine::PortValue.new("Message", JSON::Any.new("hi"))
    json_value.to_json_value.as_s.should eq("hi")

    message = Crysflow::Engine::PortValue.new(
      "Message", LangChain::Core::HumanMessage.new("hello"))
    message.to_json_value["content"].as_s.should eq("hello")
    message.to_json_value["role"].as_s.should eq("user")
  end
end
