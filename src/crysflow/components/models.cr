require "json"

module Crysflow::Components
  # Common implementation for OpenAI-compatible chat model components.
  abstract class LLMComponentBase < Base
    include LLMBehavior

    def build_chat_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      build_provider_model(inputs)
    end

    def self.factory_override : Proc(Crysflow::Engine::Inputs, LangChain::Core::BaseChatModel)?
      @@factory_override
    end

    abstract def build_provider_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel

    def self.llm_outputs : Array(OutputDef)
      [
        DSL.output("language_model", "__output_language_model", ["LanguageModel"], group_outputs: true),
        DSL.output("model_response", "__output_model_response", ["Message"], group_outputs: true),
      ]
    end

    def __output_language_model(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      Crysflow::Engine::PortValue.new("LanguageModel", build_chat_model(inputs))
    end

    def __output_model_response(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      stream_value = inputs.fields["stream"]?
      stream = stream_value ? (stream_value.as_bool? || true) : true
      run_response(inputs, sink, stream)
    end
  end

  # Generic OpenAI-compatible endpoint (OpenAI, OpenRouter, DeepSeek, Groq, vLLM…).
  @[Crysflow::Components::Component]
  class OpenAICompatibleModel < LLMComponentBase
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("language_model", "model_response")

    def self.definition : Definition
      DSL.definition(
        name: "OpenAICompatibleModel", display_name: "OpenAI Compatible Model",
        description: "Chat model served by any OpenAI-compatible endpoint (OpenAI, OpenRouter, DeepSeek, Groq, vLLM…).",
        icon: "BrainCircuit", category: "Models", bundle: "OpenAI Compatible",
        base_classes: ["LanguageModel", "Message"],
        params: Crysflow::Components::LLMBehavior.llm_params(
          "openai/gpt-4o-mini", "OPENROUTER_API_KEY", "https://openrouter.ai/api/v1",
          ["openai/gpt-4o-mini", "anthropic/claude-sonnet-4.5",
           "deepseek/deepseek-chat-v3-0324:free", "meta-llama/llama-3.3-70b-instruct:free"]),
        outputs: llm_outputs,
        module_path: "Crysflow::Components::OpenAICompatibleModel")
    end

    def build_provider_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      LangChain::Providers::OpenAICompatibleChatModel.new(
        inputs.field_str("model_name", "openai/gpt-4o-mini"),
        api_key: inputs.field_str("api_key"),
        base_url: inputs.field_str("base_url", "https://openrouter.ai/api/v1"),
        temperature: float_field(inputs, "temperature"),
        max_tokens: int_field(inputs, "max_tokens"),
        top_p: float_field(inputs, "top_p"),
        timeout: inputs.context.timeout || 120.seconds,
      )
    end
  end

  # Official OpenAI endpoint (gpt-4o family, max_completion_tokens).
  @[Crysflow::Components::Component]
  class OpenAIModel < LLMComponentBase
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("language_model", "model_response")

    def self.definition : Definition
      DSL.definition(
        name: "OpenAIModel", display_name: "OpenAI Model",
        description: "Official OpenAI chat models (api.openai.com).",
        icon: "BrainCircuit", category: "Models", bundle: "OpenAI",
        base_classes: ["LanguageModel", "Message"],
        params: Crysflow::Components::LLMBehavior.llm_params(
          "gpt-4o-mini", "OPENAI_API_KEY", "https://api.openai.com/v1",
          ["gpt-4o-mini", "gpt-4o", "gpt-5-mini"]),
        outputs: llm_outputs,
        module_path: "Crysflow::Components::OpenAIModel")
    end

    def build_provider_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      LangChain::Providers::OpenAIChatModel.new(
        inputs.field_str("model_name", "gpt-4o-mini"),
        api_key: inputs.field_str("api_key"),
        base_url: inputs.field_str("base_url", "https://api.openai.com/v1"),
        temperature: float_field(inputs, "temperature"),
        max_tokens: int_field(inputs, "max_tokens"),
        top_p: float_field(inputs, "top_p"),
        timeout: inputs.context.timeout || 120.seconds,
      )
    end
  end

  # Anthropic Messages API.
  @[Crysflow::Components::Component]
  class AnthropicModel < LLMComponentBase
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("language_model", "model_response")

    def self.definition : Definition
      DSL.definition(
        name: "AnthropicModel", display_name: "Anthropic Model",
        description: "Anthropic Claude models via the Messages API.",
        icon: "BrainCircuit", category: "Models", bundle: "Anthropic",
        base_classes: ["LanguageModel", "Message"],
        params: Crysflow::Components::LLMBehavior.llm_params(
          "claude-sonnet-4-5", "ANTHROPIC_API_KEY", "https://api.anthropic.com",
          ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1"]),
        outputs: llm_outputs,
        module_path: "Crysflow::Components::AnthropicModel")
    end

    def build_provider_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      LangChain::Providers::AnthropicChatModel.new(
        inputs.field_str("model_name", "claude-sonnet-4-5"),
        api_key: inputs.field_str("api_key"),
        base_url: inputs.field_str("base_url", "https://api.anthropic.com"),
        temperature: float_field(inputs, "temperature"),
        max_tokens: int_field(inputs, "max_tokens") || 1024,
        top_p: float_field(inputs, "top_p"),
        timeout: inputs.context.timeout || 120.seconds,
      )
    end
  end

  # Local Ollama server.
  @[Crysflow::Components::Component]
  class OllamaModel < LLMComponentBase
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("language_model", "model_response")

    def self.definition : Definition
      DSL.definition(
        name: "OllamaModel", display_name: "Ollama Model",
        description: "Local/self-hosted models served by Ollama.",
        icon: "BrainCircuit", category: "Models", bundle: "Ollama",
        base_classes: ["LanguageModel", "Message"],
        params: [
          DSL.param("model_name", widget: "StrInput", type: "str", required: true,
            default: JSON::Any.new("llama3.1"), info: "Model tag on the Ollama server."),
          DSL.param("base_url", widget: "StrInput", type: "str",
            default: JSON::Any.new("http://localhost:11434"), advanced: true),
          DSL.param("temperature", widget: "FloatInput", type: "float", advanced: true),
          DSL.param("stream", widget: "BoolInput", type: "bool",
            default: JSON::Any.new(true), advanced: true),
          DSL.handle("system_message", ["Message"], display_name: "System Message"),
          DSL.handle("input_value", ["Message"], display_name: "Input"),
        ],
        outputs: llm_outputs,
        module_path: "Crysflow::Components::OllamaModel")
    end

    def build_provider_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      LangChain::Providers::OllamaChatModel.new(
        inputs.field_str("model_name", "llama3.1"),
        base_url: inputs.field_str("base_url", "http://localhost:11434"),
        temperature: float_field(inputs, "temperature"),
      )
    end
  end

  # Embeddings over any OpenAI-compatible endpoint.
  @[Crysflow::Components::Component]
  class EmbeddingsComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("embeddings")

    @@factory_override : Proc(Crysflow::Engine::Inputs, LangChain::RAG::BaseEmbeddings)?

    def self.factory_override=(factory : Proc(Crysflow::Engine::Inputs, LangChain::RAG::BaseEmbeddings)?) : Nil
      @@factory_override = factory
    end

    def self.definition : Definition
      DSL.definition(
        name: "Embeddings", display_name: "Embeddings",
        description: "Embed texts with an OpenAI-compatible embeddings endpoint.",
        icon: "Waypoints", category: "Embeddings",
        base_classes: ["Embeddings"],
        params: [
          DSL.param("model_name", widget: "StrInput", type: "str", required: true,
            default: JSON::Any.new("text-embedding-3-small")),
          DSL.param("api_key", widget: "SecretInput", type: "secret", password: true,
            global_variable: "OPENAI_API_KEY"),
          DSL.param("base_url", widget: "StrInput", type: "str",
            default: JSON::Any.new("https://api.openai.com/v1"), advanced: true),
          DSL.param("dimensions", widget: "IntInput", type: "int", advanced: true),
          DSL.handle("input_value", ["Message", "Data"]),
        ],
        outputs: [DSL.output("embeddings", "__output_embeddings", ["Embeddings"])],
        module_path: "Crysflow::Components::EmbeddingsComponent")
    end

    def __output_embeddings(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      embeddings = build_embeddings(inputs)
      texts = inputs.edge_values("input_value").map { |pv| Support.message_text(pv) }
      texts = [inputs.field_str("input_value", "")] if texts.empty?
      vectors = embeddings.embed_documents(texts)
      # Carry both the model (for downstream vector stores) and the vectors.
      Crysflow::Engine::PortValue.new("Embeddings",
        Crysflow::Engine::EmbeddingsHandle.new(embeddings),
        JSON::Any.new(vectors.map { |v| JSON::Any.new(v.map { |x| JSON::Any.new(x) }) }))
    end

    private def build_embeddings(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::BaseEmbeddings
      if override = @@factory_override
        return override.call(inputs)
      end
      LangChain::Providers::OpenAICompatibleEmbeddings.new(
        model: inputs.field_str("model_name", "text-embedding-3-small"),
        api_key: inputs.field_str("api_key"),
        base_url: inputs.field_str("base_url", "https://api.openai.com/v1"),
        dimensions: inputs.fields["dimensions"]?.try { |v| (v.as_i64? || v.as_f?.try(&.to_i64)).try(&.to_i32) },
        timeout: inputs.context.timeout || 60.seconds,
      )
    end
  end
end
