require "json"

module Crysflow::Components
  # Provider presets for the OpenAI-compatible bundle: one-click entries
  # pre-filled with base URL, default model and the expected secret variable.
  record ProviderPreset, name : String, base_url : String, model_name : String, api_key_var : String, note : String

  module Bundles
    OPENAI_COMPATIBLE = [
      ProviderPreset.new("OpenRouter", "https://openrouter.ai/api/v1", "openai/gpt-4o-mini", "OPENROUTER_API_KEY", "Free :free models available."),
      ProviderPreset.new("OpenAI", "https://api.openai.com/v1", "gpt-4o-mini", "OPENAI_API_KEY", "Official OpenAI endpoint."),
      ProviderPreset.new("DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat", "DEEPSEEK_API_KEY", ""),
      ProviderPreset.new("Groq", "https://api.groq.com/openai/v1", "llama-3.3-70b-versatile", "GROQ_API_KEY", ""),
      ProviderPreset.new("Together", "https://api.together.xyz/v1", "meta-llama/Llama-3.3-70B-Instruct-Turbo", "TOGETHER_API_KEY", ""),
      ProviderPreset.new("Ollama (OpenAI API)", "http://localhost:11434/v1", "llama3.1", "", "Local server, no key required."),
      ProviderPreset.new("vLLM (local)", "http://localhost:8000/v1", "meta-llama/Llama-3.1-8B-Instruct", "", "Self-hosted vLLM server."),
    ]

    def self.all : Array(NamedTuple(name: String, presets: Array(ProviderPreset)))
      [
        {name: "OpenAI", presets: OPENAI_COMPATIBLE.select { |p| p.name == "OpenAI" }},
        {name: "OpenAI Compatible", presets: OPENAI_COMPATIBLE},
        {name: "Anthropic", presets: [ProviderPreset.new("Anthropic", "https://api.anthropic.com", "claude-sonnet-4-5", "ANTHROPIC_API_KEY", "")]},
        {name: "Ollama", presets: [ProviderPreset.new("Ollama", "http://localhost:11434", "llama3.1", "", "Local server.")]},
        {name: "Tools", presets: [] of ProviderPreset},
        {name: "MCP", presets: [] of ProviderPreset},
        {name: "Web/Search", presets: [] of ProviderPreset},
        {name: "Databases", presets: [] of ProviderPreset},
      ]
    end

    def self.to_json_object : Hash(String, JSON::Any)
      bundles = {} of String => JSON::Any
      all.each do |bundle|
        bundles[bundle[:name]] = JSON::Any.new(bundle[:presets].map do |preset|
          JSON::Any.new({
            "name"        => JSON::Any.new(preset.name),
            "base_url"    => JSON::Any.new(preset.base_url),
            "model_name"  => JSON::Any.new(preset.model_name),
            "api_key_var" => JSON::Any.new(preset.api_key_var),
            "note"        => JSON::Any.new(preset.note),
          })
        end)
      end
      {"bundles" => JSON::Any.new(bundles)}
    end
  end
end

# GET /api/v1/bundles — provider presets for one-click model components.
get "/api/v1/bundles" do |env|
  env.response.content_type = "application/json"
  Crysflow::Components::Bundles.to_json_object.to_json
end
