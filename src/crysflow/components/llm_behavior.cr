require "json"

module Crysflow::Components
  # Shared LLM component behavior: builds a `langchain.cr` chat model from
  # fields, exposes the model itself (`language_model` output) and a
  # streamed/plain model response (`model_response` output).
  module LLMBehavior
    def build_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      raise "abstract: include LLMBehavior and define build_chat_model"
    end

    abstract def build_chat_model(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel

    # Message inputs: incoming edges (in order) or a bare text field.
    def collect_messages(inputs : Crysflow::Engine::Inputs) : Array(LangChain::Core::Message)
      messages = [] of LangChain::Core::Message
      %w[system_message input_value].each do |field|
        inputs.edge_values(field).each do |value|
          case runtime = value.value
          when LangChain::Core::Message
            messages << runtime
          when JSON::Any
            text = runtime.as_s? || runtime.to_json
            messages << (field == "system_message" ? LangChain::Core::SystemMessage.new(text) : LangChain::Core::HumanMessage.new(text))
          end
        end
      end
      if messages.empty?
        text = inputs.field_str("input_value", "")
        messages << LangChain::Core::HumanMessage.new(text) unless text.empty?
      end
      messages
    end

    def run_response(
      inputs : Crysflow::Engine::Inputs,
      sink : Proc(JSON::Any, Nil),
      stream : Bool,
    ) : Crysflow::Engine::PortValue
      model = build_chat_model(inputs)
      messages = collect_messages(inputs)
      config = inputs.context.langchain_config

      if stream
        final = model.stream(messages, config) do |chunk|
          raise Crysflow::Engine::CancelledError.new if inputs.context.cancelled?

          content = chunk.content
          sink.call(JSON::Any.new({"delta" => JSON::Any.new(content)})) unless content.empty?
          chunk.tool_call_chunks.try do |tc_chunks|
            tc_chunks.each do |tc|
              sink.call(JSON::Any.new({
                "tool_call" => JSON::Any.new({
                  "index"           => JSON::Any.new(tc.index),
                  "id"              => tc.id ? JSON::Any.new(tc.id) : JSON::Any.new(nil),
                  "name"            => tc.name ? JSON::Any.new(tc.name) : JSON::Any.new(nil),
                  "arguments_delta" => tc.arguments_delta ? JSON::Any.new(tc.arguments_delta) : JSON::Any.new(nil),
                }),
              }))
            end
          end
        end
        Crysflow::Engine::PortValue.new("Message", final)
      else
        response = model.invoke(messages, config)
        Crysflow::Engine::PortValue.new("Message", response)
      end
    end

    def self.llm_params(
      model_name : String,
      api_key_var : String,
      base_url : String,
      dropdown_options : Array(String),
    ) : Array(Crysflow::Components::Param)
      [
        Crysflow::Components::DSL.param("model_name", widget: "DropdownInput", type: "str", required: true,
          default: JSON::Any.new(model_name), options: dropdown_options,
          info: "Model slug (provider/model on OpenRouter-style endpoints)."),
        Crysflow::Components::DSL.param("api_key", widget: "SecretInput", type: "secret", password: true,
          global_variable: api_key_var, info: "Supplied by a global variable."),
        Crysflow::Components::DSL.param("base_url", widget: "StrInput", type: "str",
          default: JSON::Any.new(base_url), advanced: true),
        Crysflow::Components::DSL.param("temperature", widget: "FloatInput", type: "float", advanced: true,
          info: "Sampling temperature (omit for the provider default)."),
        Crysflow::Components::DSL.param("max_tokens", widget: "IntInput", type: "int", advanced: true,
          info: "Maximum tokens to generate."),
        Crysflow::Components::DSL.param("top_p", widget: "FloatInput", type: "float", advanced: true),
        Crysflow::Components::DSL.param("stream", widget: "BoolInput", type: "bool",
          default: JSON::Any.new(true), advanced: true),
        Crysflow::Components::DSL.handle("system_message", ["Message"], display_name: "System Message"),
        Crysflow::Components::DSL.handle("input_value", ["Message"], display_name: "Input"),
        Crysflow::Components::DSL.handle("memory", ["Memory"], display_name: "Memory"),
      ]
    end

    def float_field(inputs : Crysflow::Engine::Inputs, name : String) : Float64?
      inputs.fields[name]?.try { |v| v.as_f? || v.as_i64?.try(&.to_f64) }
    end

    def int_field(inputs : Crysflow::Engine::Inputs, name : String) : Int32?
      inputs.fields[name]?.try { |v| (v.as_i64? || v.as_f?.try(&.to_i64)).try(&.to_i32) }
    end
  end
end
