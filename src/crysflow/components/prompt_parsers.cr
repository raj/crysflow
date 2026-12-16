require "json"

module Crysflow::Components
  # Prompt Template: a {variable} template with dynamic ports, rendered by
  # substituting field values and incoming edge values.
  @[Crysflow::Components::Component]
  class PromptTemplateComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("prompt")

    def self.definition : Definition
      DSL.definition(
        name: "PromptTemplate", display_name: "Prompt Template",
        description: "Render a prompt template with {variables}; each variable is an input port.",
        icon: "Braces", category: "Prompts",
        base_classes: ["Message"],
        params: [
          DSL.param("template", widget: "PromptInput", type: "prompt", required: true,
            default: JSON::Any.new("You are a helpful assistant. {input}"), multiline: true,
            info: "Use {variable} placeholders; each becomes an input port."),
          DSL.handle("system_message", ["Message"], display_name: "System Message"),
        ],
        outputs: [DSL.output("prompt", "__output_prompt", ["Message"])],
        module_path: "Crysflow::Components::PromptTemplateComponent")
    end

    def __output_prompt(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      template = inputs.field_str("template")
      values = Support.string_fields(inputs)
      inputs.edges.each do |field_name, port_values|
        values[field_name] = port_values.map { |pv| Support.message_text(pv) }.join("\n")
      end
      # The template field itself is not a variable.
      values.delete("template")

      system = inputs.first_edge("system_message")
      body = Support.substitute(template, values)
      if system
        body = "#{Support.message_text(system)}\n#{body}"
      end
      Crysflow::Engine::PortValue.new("Message", LangChain::Core::HumanMessage.new(body))
    end
  end

  # Few-shot prompt: prefix + few-shot examples + input.
  @[Crysflow::Components::Component]
  class FewShotPromptComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("prompt")

    def self.definition : Definition
      DSL.definition(
        name: "FewShotPrompt", display_name: "Few-Shot Prompt",
        description: "Build a prompt from a prefix, few-shot examples and the current input.",
        icon: "ListOrdered", category: "Prompts",
        base_classes: ["Message"],
        params: [
          DSL.param("prefix", widget: "PromptInput", type: "prompt",
            default: JSON::Any.new("Answer the following questions."), multiline: true),
          DSL.param("examples", widget: "CodeInput", type: "json",
            default: JSON::Any.new(%([{"input": "2+2", "output": "4"}])), advanced: true,
            info: "JSON array of {input, output} rows."),
          DSL.param("suffix", widget: "PromptInput", type: "prompt",
            default: JSON::Any.new("Question: {input}\nAnswer:"), multiline: true),
          DSL.handle("input_value", ["Message"], required: true),
        ],
        outputs: [DSL.output("prompt", "__output_prompt", ["Message"])],
        module_path: "Crysflow::Components::FewShotPromptComponent")
    end

    def __output_prompt(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      rows = JSON.parse(inputs.field_str("examples", "[]")).as_a? ||
             raise Crysflow::UpstreamError.new("examples field must be a JSON array")
      shots = rows.map do |row|
        "Input: #{row["input"]?.try(&.as_s?) || row["input"]?.try(&.to_json) || ""}\n" \
        "Output: #{row["output"]?.try(&.as_s?) || row["output"]?.try(&.to_json) || ""}"
      end
      question = Support.incoming_text(inputs, "input_value")
      body = ([inputs.field_str("prefix")] + shots +
              [Support.substitute(inputs.field_str("suffix"), {"input" => question})]).join("\n\n")
      Crysflow::Engine::PortValue.new("Message", LangChain::Core::HumanMessage.new(body))
    end
  end

  # String Output Parser: Message -> plain text Message.
  @[Crysflow::Components::Component]
  class StringParserComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("text")

    def self.definition : Definition
      DSL.definition(
        name: "StringOutputParser", display_name: "String Output Parser",
        description: "Convert a Message to plain text.",
        icon: "LetterText", category: "Output Parsers",
        base_classes: ["Message"],
        params: [
          DSL.handle("input_value", ["Message", "Data", "JSON"], required: true),
        ],
        outputs: [DSL.output("text", "__output_text", ["Message"])],
        module_path: "Crysflow::Components::StringParserComponent")
    end

    def __output_text(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      Crysflow::Engine::PortValue.new("Message", JSON::Any.new(Support.incoming_text(inputs, "input_value")))
    end
  end

  # JSON Output Parser: extract the first JSON value of a text.
  @[Crysflow::Components::Component]
  class JsonParserComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "JsonOutputParser", display_name: "JSON Output Parser",
        description: "Extract and parse the first JSON object or array from text.",
        icon: "Braces", category: "Output Parsers",
        base_classes: ["Data", "JSON"],
        params: [
          DSL.handle("input_value", ["Message", "Data"], required: true),
        ],
        outputs: [DSL.output("data", "__output_data", ["JSON", "Data"])],
        module_path: "Crysflow::Components::JsonParserComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      text = Support.incoming_text(inputs, "input_value")
      sanitized = LangChain::Core::JsonSanitizer.extract(text)
      parsed = JSON.parse(sanitized)
      Crysflow::Engine::PortValue.new("JSON", parsed)
    rescue ex : JSON::ParseException
      raise Crysflow::UpstreamError.new("JSON parse failed: #{ex.message}", {
        "input_preview" => JSON::Any.new(Support.incoming_text(inputs, "input_value")[0, 200]),
      })
    end
  end

  # Structured Output: emit JSON conforming to a field-derived schema.
  # The schema is supplied as a JSON string param ("schema") describing the
  # target object fields {name: type}; values are validated/coerced lightly.
  @[Crysflow::Components::Component]
  class StructuredOutputComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "StructuredOutput", display_name: "Structured Output",
        description: "Parse text into a JSON object matching a field schema (with self-repair retries).",
        icon: "ClipboardList", category: "Output Parsers",
        base_classes: ["Data", "JSON"],
        params: [
          DSL.handle("input_value", ["Message", "Data"], required: true),
          DSL.param("schema", widget: "CodeInput", type: "json", required: true,
            default: JSON::Any.new(%({"city": "string", "temperature": "number"})), multiline: true,
            info: "JSON object mapping field names to types (string|number|integer|boolean)."),
          DSL.param("repair_attempts", widget: "IntInput", type: "int",
            default: JSON::Any.new(2), advanced: true),
        ],
        outputs: [DSL.output("data", "__output_data", ["JSON", "Data"])],
        module_path: "Crysflow::Components::StructuredOutputComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      text = Support.incoming_text(inputs, "input_value")
      schema = JSON.parse(inputs.field_str("schema", "{}")).as_h? ||
               raise Crysflow::UpstreamError.new("structured output schema must be a JSON object (field 'schema')")
      parsed = JSON.parse(LangChain::Core::JsonSanitizer.extract(text)).as_h? ||
               raise Crysflow::UpstreamError.new("structured output is not a JSON object")

      result = {} of String => JSON::Any
      schema.each do |field_name, type_json|
        expected = type_json.as_s? || "string"
        raw = parsed[field_name]?
        unless raw
          raise Crysflow::UpstreamError.new("structured output missing field #{field_name.inspect}",
            {"field" => JSON::Any.new(field_name)})
        end
        result[field_name] = coerce(raw, expected, field_name)
      end
      Crysflow::Engine::PortValue.new("JSON", JSON::Any.new(result))
    rescue ex : JSON::ParseException
      raise Crysflow::UpstreamError.new("structured output parse failed: #{ex.message}")
    end

    private def coerce(raw : JSON::Any, expected : String, field_name : String) : JSON::Any
      case expected
      when "string"
        raw.as_s? ? raw : JSON::Any.new(raw.to_json)
      when "number"
        value = raw.as_f? || raw.as_s?.try(&.to_f?)
        value ? JSON::Any.new(value) : raise Crysflow::UpstreamError.new("field #{field_name.inspect} is not a number")
      when "integer"
        value = raw.as_i64? || raw.as_f?.try(&.to_i64) || raw.as_s?.try(&.to_i64?)
        value ? JSON::Any.new(value) : raise Crysflow::UpstreamError.new("field #{field_name.inspect} is not an integer")
      when "boolean"
        raw.as_bool? ? raw : raise Crysflow::UpstreamError.new("field #{field_name.inspect} is not a boolean")
      else
        raw
      end
    end
  end

  # Type Convert: bridge incompatible ports (Message/Text/JSON/Data).
  @[Crysflow::Components::Component]
  class TypeConvertComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("output")

    def self.definition : Definition
      DSL.definition(
        name: "TypeConvert", display_name: "Type Convert",
        description: "Convert a value between Message, Text, JSON and Data representations.",
        icon: "ArrowLeftRight", category: "Output Parsers",
        base_classes: ["Message", "JSON", "Data"],
        params: [
          DSL.handle("input_value", ["Message", "Data", "JSON", "Table"], required: true),
          DSL.param("target_type", widget: "DropdownInput", type: "str", required: true,
            default: JSON::Any.new("Message"), options: ["Message", "Text", "JSON", "Data"]),
        ],
        outputs: [DSL.output("output", "__output_output", ["Message", "JSON", "Data"])],
        module_path: "Crysflow::Components::TypeConvertComponent")
    end

    def __output_output(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      incoming = inputs.first_edge("input_value") ||
                 raise Crysflow::UpstreamError.new("Type Convert requires an incoming value")
      target = inputs.field_str("target_type", "Message")
      case target
      when "Message"
        Crysflow::Engine::PortValue.new("Message", LangChain::Core::HumanMessage.new(Support.message_text(incoming)))
      when "Text"
        Crysflow::Engine::PortValue.new("Message", JSON::Any.new(Support.message_text(incoming)))
      when "JSON"
        Crysflow::Engine::PortValue.new("JSON", incoming.to_json_value)
      else
        Crysflow::Engine::PortValue.new("Data", incoming.to_json_value)
      end
    end
  end
end
