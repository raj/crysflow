require "../spec_helper"

def comp_inputs(
  fields : Hash(String, JSON::Any) = {} of String => JSON::Any,
  edges : Hash(String, Array(Crysflow::Engine::PortValue)) = {} of String => Array(Crysflow::Engine::PortValue),
) : Crysflow::Engine::Inputs
  Crysflow::Engine::Inputs.new(Crysflow::Engine::RunContext.new(flow_id: "f"),
    fields: fields, edges: edges)
end

def msg_value(text : String) : Crysflow::Engine::PortValue
  Crysflow::Engine::PortValue.new("Message", LangChain::Core::HumanMessage.new(text))
end

describe Crysflow::Components::PromptTemplateComponent do
  it "renders variables from fields and edges" do
    component = Crysflow::Components::PromptTemplateComponent.new
    inputs = comp_inputs(
      fields: {
        "template" => JSON::Any.new("Summarize: {text}"),
        "text"     => JSON::Any.new("a long article"),
      },
      edges: {"ignored_port" => [msg_value("unused")]},
    )
    value = component.execute(inputs, "prompt", ->(_j : JSON::Any) { })
    value.to_json_value["content"].as_s.should eq("Summarize: a long article")
  end

  it "prepends the system message and reads variables from edges" do
    component = Crysflow::Components::PromptTemplateComponent.new
    inputs = comp_inputs(
      fields: {"template" => JSON::Any.new("Translate: {text}")},
      edges: {
        "text"           => [msg_value("bonjour")],
        "system_message" => [msg_value("You translate into English.")],
      },
    )
    value = component.execute(inputs, "prompt", ->(_j : JSON::Any) { })
    value.to_json_value["content"].as_s.should eq("You translate into English.\nTranslate: bonjour")
  end

  it "fails clearly on missing variables" do
    component = Crysflow::Components::PromptTemplateComponent.new
    inputs = comp_inputs(fields: {"template" => JSON::Any.new("Hi {name}")})
    expect_raises(Crysflow::UpstreamError, /missing prompt variables: name/) do
      component.execute(inputs, "prompt", ->(_j : JSON::Any) { })
    end
  end
end

describe Crysflow::Components::FewShotPromptComponent do
  it "builds prefix + examples + question" do
    component = Crysflow::Components::FewShotPromptComponent.new
    inputs = comp_inputs(
      fields: {
        "prefix"   => JSON::Any.new("Answer questions."),
        "examples" => JSON::Any.new(%([{"input": "2+2", "output": "4"}])),
        "suffix"   => JSON::Any.new("Question: {input}\nAnswer:"),
      },
      edges: {"input_value" => [msg_value("3+3")]},
    )
    value = component.execute(inputs, "prompt", ->(_j : JSON::Any) { })
    value.to_json_value["content"].as_s.should eq(
      "Answer questions.\n\nInput: 2+2\nOutput: 4\n\nQuestion: 3+3\nAnswer:")
  end
end

describe Crysflow::Components::JsonParserComponent do
  it "extracts JSON embedded in text" do
    component = Crysflow::Components::JsonParserComponent.new
    inputs = comp_inputs(edges: {"input_value" => [msg_value(%(prefix {"a": 1} suffix))]})
    value = component.execute(inputs, "data", ->(_j : JSON::Any) { })
    value.to_json_value["a"].as_i.should eq(1)
  end

  it "raises a typed error on invalid JSON" do
    component = Crysflow::Components::JsonParserComponent.new
    inputs = comp_inputs(edges: {"input_value" => [msg_value("not json")]})
    expect_raises(Crysflow::UpstreamError, /JSON parse failed/) do
      component.execute(inputs, "data", ->(_j : JSON::Any) { })
    end
  end
end

describe Crysflow::Components::StructuredOutputComponent do
  it "validates and coerces fields against the schema" do
    component = Crysflow::Components::StructuredOutputComponent.new
    inputs = comp_inputs(
      fields: {
        "schema" => JSON::Any.new(%({"city": "string", "temperature": "number", "count": "integer"})),
      },
      edges: {"input_value" => [msg_value(%({"city": "Paris", "temperature": 20, "count": 3}))]},
    )
    value = component.execute(inputs, "data", ->(_j : JSON::Any) { })
    value.to_json_value["city"].as_s.should eq("Paris")
    value.to_json_value["temperature"].as_f.should eq(20.0)
    value.to_json_value["count"].as_i.should eq(3)
  end

  it "fails when a field is missing" do
    component = Crysflow::Components::StructuredOutputComponent.new
    inputs = comp_inputs(
      fields: {"schema" => JSON::Any.new(%({"city": "string"}))},
      edges: {"input_value" => [msg_value(%({"temperature": 20}))]},
    )
    expect_raises(Crysflow::UpstreamError, /missing field "city"/) do
      component.execute(inputs, "data", ->(_j : JSON::Any) { })
    end
  end
end

describe Crysflow::Components::TypeConvertComponent do
  it "converts Message to JSON and back" do
    component = Crysflow::Components::TypeConvertComponent.new
    to_json = comp_inputs(
      fields: {"target_type" => JSON::Any.new("JSON")},
      edges: {"input_value" => [msg_value("hello")]})
    value = component.execute(to_json, "output", ->(_j : JSON::Any) { })
    value.type.should eq("JSON")

    to_msg = comp_inputs(
      fields: {"target_type" => JSON::Any.new("Message")},
      edges: {"input_value" => [Crysflow::Engine::PortValue.new("JSON", JSON::Any.new("hi"))]})
    value2 = component.execute(to_msg, "output", ->(_j : JSON::Any) { })
    value2.to_json_value["content"].as_s.should eq("hi")
  end
end
