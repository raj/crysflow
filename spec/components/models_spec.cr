require "../spec_helper"
require "../support/stub_components"

# LLM component wired to the fake model (test seam via subclassing).
class FakeLLMComponent < Crysflow::Components::LLMComponentBase
  Crysflow::Components.outputs_handler("language_model", "model_response")

  def self.definition : Crysflow::Components::Definition
    Crysflow::Components::DSL.definition(
      name: "FakeLLM", display_name: "Fake LLM",
      params: [
        Crysflow::Components::DSL.param("stream", widget: "BoolInput", type: "bool",
          default: JSON::Any.new(true)),
        Crysflow::Components::DSL.handle("input_value", ["Message"]),
      ],
      outputs: llm_outputs,
      module_path: "FakeLLMComponent")
  end

  def build_provider_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
    FakeChatModel.new("streamed answer").as(LangChain::Core::BaseChatModel)
  end
end

private def llm_inputs(
  fields : Hash(String, JSON::Any) = {} of String => JSON::Any,
  edges : Hash(String, Array(Crysflow::Engine::PortValue)) = {} of String => Array(Crysflow::Engine::PortValue),
) : Crysflow::Engine::Inputs
  Crysflow::Engine::Inputs.new(Crysflow::Engine::RunContext.new(flow_id: "f"),
    fields: fields, edges: edges)
end

describe "LLM components" do
  before_all do
    Crysflow::Components::EmbeddingsComponent.factory_override = ->(_inputs : Crysflow::Engine::Inputs) {
      FakeEmbeddings.new.as(LangChain::RAG::BaseEmbeddings)
    }
  end

  after_all do
    Crysflow::Components::EmbeddingsComponent.factory_override = nil
  end

  it "exposes language_model and model_response outputs on every provider component" do
    Crysflow::Components::Registry.boot!
    %w[OpenAICompatibleModel OpenAIModel AnthropicModel OllamaModel].each do |type|
      definition = Crysflow::Components::Registry.get(type)
      definition.should_not be_nil
      definition.not_nil!.outputs.map(&.name).should eq(["language_model", "model_response"])
    end
  end

  it "streams tokens through the sink on model_response" do
    component = FakeLLMComponent.new
    inputs = llm_inputs(
      fields: {"stream" => JSON::Any.new(true)},
      edges: {"input_value" => [Crysflow::Engine::PortValue.new("Message", JSON::Any.new("hi"))]},
    )
    deltas = [] of String
    value = component.execute(inputs, "model_response", ->(j : JSON::Any) { deltas << j["delta"].as_s })
    value.to_json_value["content"].as_s.should eq("streamed answer")
    deltas.join.should eq("streamed answer")
  end

  it "returns the model object itself on language_model" do
    component = FakeLLMComponent.new
    value = component.execute(llm_inputs(), "language_model", ->(_j : JSON::Any) { })
    value.type.should eq("LanguageModel")
    value.value.as(FakeChatModel).should be_a(FakeChatModel)
  end

  it "embeds texts through the embeddings component" do
    component = Crysflow::Components::Registry.factory("Embeddings").not_nil!.call
    inputs = llm_inputs(edges: {
      "input_value" => [
        Crysflow::Engine::PortValue.new("Message", JSON::Any.new("ab")),
        Crysflow::Engine::PortValue.new("Message", JSON::Any.new("c")),
      ],
    })
    value = component.execute(inputs, "embeddings", ->(_j : JSON::Any) { })
    vectors = value.to_json_value.as_a
    vectors.size.should eq(2)
    vectors[0].as_a.map(&.as_f).should eq([2.0, 1.0, 0.5])
    value.value.as(Crysflow::Engine::EmbeddingsHandle).embeddings
      .should be_a(FakeEmbeddings)
  end
end
