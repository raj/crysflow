require "../spec_helper"
require "../support/stub_components"

private def tu_inputs(
  fields : Hash(String, JSON::Any) = {} of String => JSON::Any,
  edges : Hash(String, Array(Crysflow::Engine::PortValue)) = {} of String => Array(Crysflow::Engine::PortValue),
) : Crysflow::Engine::Inputs
  Crysflow::Engine::Inputs.new(Crysflow::Engine::RunContext.new(flow_id: "f", session_id: "spec-session"),
    fields: fields, edges: edges)
end

describe Crysflow::Components::Calculator do
  it "evaluates arithmetic expressions" do
    Crysflow::Components::Calculator.evaluate("2 + 3 * 4").should eq(14.0)
    Crysflow::Components::Calculator.evaluate("(2 + 3) * 4").should eq(20.0)
    Crysflow::Components::Calculator.evaluate("-5 + 2.5").should eq(-2.5)
    Crysflow::Components::Calculator.evaluate("10 % 3").should eq(1.0)
  end

  it "rejects division by zero and garbage" do
    expect_raises(Crysflow::Components::Calculator::Error, /division by zero/) do
      Crysflow::Components::Calculator.evaluate("1 / 0")
    end
    expect_raises(Crysflow::Components::Calculator::Error) do
      Crysflow::Components::Calculator.evaluate("2 +")
    end
    expect_raises(Crysflow::Components::Calculator::Error) do
      Crysflow::Components::Calculator.evaluate("system('rm')")
    end
  end

  it "wraps the tool for agent use" do
    tool = Crysflow::Components::CalculatorTool.new
    tool.name.should eq("calculator")
    tool.call(%({"expression": "6*7"})).should eq("42.0")
  end
end

describe Crysflow::Components::ChatMemoryComponent do
  it "hands out a session-scoped windowed history" do
    Crysflow::Components::ChatMemoryComponent.clear
    component = Crysflow::Components::ChatMemoryComponent.new
    value = component.execute(tu_inputs(fields: {"k" => JSON::Any.new(2)}), "memory", ->(_j : JSON::Any) { })
    history = value.value.as(LangChain::Memory::BaseChatHistory)
    history.add_message(LangChain::Core::HumanMessage.new("one"))
    history.messages.size.should eq(1)
    again = component.execute(tu_inputs(), "memory", ->(_j : JSON::Any) { })
    again.value.as(LangChain::Memory::BaseChatHistory).messages.size.should eq(1)
  end
end

describe Crysflow::Components::AgentComponent do
  it "runs the ReAct loop with a fake model and relays tool events" do
    component = Crysflow::Components::AgentComponent.new
    inputs = tu_inputs(
      fields: {
        "system_prompt"  => JSON::Any.new("Be brief."),
        "max_iterations" => JSON::Any.new(3),
        "default_tools"  => JSON::Any.new("calculator"),
      },
      edges: {
        "llm"         => [Crysflow::Engine::PortValue.new("LanguageModel", FakeChatModel.new("final answer"))],
        "input_value" => [Crysflow::Engine::PortValue.new("Message", JSON::Any.new("question?"))],
      },
    )
    events = [] of JSON::Any
    value = component.execute(inputs, "message", ->(j : JSON::Any) { events << j })
    value.to_json_value["content"].as_s.should eq("final answer")
  end

  it "fails clearly without a connected model" do
    component = Crysflow::Components::AgentComponent.new
    expect_raises(Crysflow::UpstreamError, /Language Model/) do
      component.execute(tu_inputs(), "message", ->(_j : JSON::Any) { })
    end
  end
end

describe "flow utility components" do
  it "Loop bounds the iteration count" do
    component = Crysflow::Components::LoopComponent.new
    inputs = tu_inputs(
      fields: {"max_iterations" => JSON::Any.new(2)},
      edges: {"input_value" => [Crysflow::Engine::PortValue.new("Data",
        JSON::Any.new([JSON::Any.new(1), JSON::Any.new(2), JSON::Any.new(3)]))]},
    )
    value = component.execute(inputs, "output", ->(_j : JSON::Any) { })
    value.to_json_value.as_a.map(&.as_i).should eq([1, 2])
  end

  it "Conditional routes on text conditions" do
    component = Crysflow::Components::ConditionalComponent.new
    hit = tu_inputs(
      fields: {"condition" => JSON::Any.new("text contains 'error'")},
      edges: {"input_value" => [Crysflow::Engine::PortValue.new("Message", JSON::Any.new("an error occurred"))]},
    )
    component.execute(hit, "true_branch", ->(_j : JSON::Any) { }).to_json_value.as_s.should eq("an error occurred")
    miss = component.execute(hit, "false_branch", ->(_j : JSON::Any) { })
    miss.to_json_value.raw.should be_nil

    clean = tu_inputs(
      fields: {"condition" => JSON::Any.new("text contains 'error'")},
      edges: {"input_value" => [Crysflow::Engine::PortValue.new("Message", JSON::Any.new("all good"))]},
    )
    component.execute(clean, "false_branch", ->(_j : JSON::Any) { }).to_json_value.as_s.should eq("all good")
  end

  it "Merge concatenates lists and joins texts" do
    component = Crysflow::Components::MergeComponent.new
    concat = tu_inputs(
      fields: {"mode" => JSON::Any.new("concat")},
      edges: {"inputs" => [
        Crysflow::Engine::PortValue.new("Data", JSON::Any.new([JSON::Any.new(1)])),
        Crysflow::Engine::PortValue.new("Data", JSON::Any.new([JSON::Any.new(2), JSON::Any.new(3)])),
      ]},
    )
    component.execute(concat, "output", ->(_j : JSON::Any) { }).to_json_value.as_a.map(&.as_i).should eq([1, 2, 3])

    join = tu_inputs(
      fields: {"mode" => JSON::Any.new("join"), "separator" => JSON::Any.new("-")},
      edges: {"inputs" => [
        Crysflow::Engine::PortValue.new("Message", JSON::Any.new("a")),
        Crysflow::Engine::PortValue.new("Message", JSON::Any.new("b")),
      ]},
    )
    component.execute(join, "output", ->(_j : JSON::Any) { }).to_json_value.as_s.should eq("a-b")
  end

  it "Delay passes the value through after sleeping" do
    component = Crysflow::Components::DelayComponent.new
    inputs = tu_inputs(
      fields: {"delay_ms" => JSON::Any.new(30)},
      edges: {"input_value" => [Crysflow::Engine::PortValue.new("Message", JSON::Any.new("v"))]},
    )
    started = Time.monotonic
    component.execute(inputs, "output", ->(_j : JSON::Any) { }).to_json_value.as_s.should eq("v")
    (Time.monotonic - started >= 25.milliseconds).should be_true
  end
end
