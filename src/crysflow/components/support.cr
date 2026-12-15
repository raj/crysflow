require "json"

module Crysflow::Components
  # Shared helpers for component implementations.
  module Support
    # Text of an incoming port value (string passthrough, Message content,
    # JSON string, else its JSON projection).
    def self.text_of(value : Crysflow::Engine::PortValue) : String
      json = value.to_json_value
      json.as_s? || value.value.as(LangChain::Core::Message).content rescue json.to_json
    end

    def self.message_text(value : Crysflow::Engine::PortValue) : String
      case runtime = value.value
      when LangChain::Core::Message then runtime.content
      when JSON::Any                then runtime.as_s? || runtime.to_json
      else                               value.to_json_value.to_json
      end
    end

    # First incoming edge value on a field, JSON-projected as text.
    def self.incoming_text(inputs : Crysflow::Engine::Inputs, field : String) : String
      if value = inputs.first_edge(field)
        message_text(value)
      else
        inputs.field_str(field, "")
      end
    end

    # Prompt substitution with {var} placeholders (single pass). Raises
    # UpstreamError listing missing variables.
    def self.substitute(template : String, values : Hash(String, String)) : String
      required = template.scan(/\{(\w+)\}/).map { |m| m[1] }.uniq
      missing = required.reject { |name| values.has_key?(name) }
      unless missing.empty?
        raise Crysflow::UpstreamError.new(
          "missing prompt variables: #{missing.join(", ")}",
          {"missing" => JSON::Any.new(missing.map { |m| JSON::Any.new(m) })})
      end
      template.gsub(/\{(\w+)\}/) { values[$1] }
    end

    # Field values as strings (for prompt variable resolution).
    def self.string_fields(inputs : Crysflow::Engine::Inputs) : Hash(String, String)
      values = {} of String => String
      inputs.fields.each do |name, value|
        values[name] = value.as_s? || value.to_json
      end
      values
    end
  end
end
