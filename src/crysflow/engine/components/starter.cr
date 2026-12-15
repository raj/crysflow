require "json"

module Crysflow::Engine
  # Chat Input: exposes the run's input value as a Message port value.
  @[Crysflow::Components::Component]
  class ChatInputComponent < Crysflow::Components::Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("message")

    def self.definition : Crysflow::Components::Definition
      Crysflow::Components::DSL.definition(
        name: "ChatInput", display_name: "Chat Input",
        description: "Get chat inputs from the Playground.",
        icon: "MessagesSquare", category: "Inputs & Outputs",
        base_classes: ["Message"],
        params: [
          Crysflow::Components::DSL.param("input_value", widget: "MessageTextInput", type: "str",
            info: "Message to be passed as input.", default: JSON::Any.new("")),
          Crysflow::Components::DSL.param("sender", widget: "DropdownInput", type: "str",
            default: JSON::Any.new("User"), options: ["User", "Machine"], advanced: true),
          Crysflow::Components::DSL.param("sender_name", widget: "MessageTextInput", type: "str",
            default: JSON::Any.new("User"), advanced: true),
          Crysflow::Components::DSL.param("should_store_message", widget: "BoolInput", type: "bool",
            default: JSON::Any.new(true), advanced: true),
        ],
        outputs: [Crysflow::Components::DSL.output("message", "__output_message", ["Message"])],
        module_path: "Crysflow::Engine::ChatInputComponent")
    end

    def __output_message(inputs : Inputs, sink : Proc(JSON::Any, Nil)) : PortValue
      PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value")))
    end
  end

  # Chat Output: passes its incoming edge value through as the terminal output.
  @[Crysflow::Components::Component]
  class ChatOutputComponent < Crysflow::Components::Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("message")

    def self.definition : Crysflow::Components::Definition
      Crysflow::Components::DSL.definition(
        name: "ChatOutput", display_name: "Chat Output",
        description: "Display a chat message in the Playground.",
        icon: "MessagesSquare", category: "Inputs & Outputs",
        base_classes: ["Message"],
        params: [
          Crysflow::Components::DSL.handle("input_value", ["Message"], required: true),
          Crysflow::Components::DSL.param("should_store_message", widget: "BoolInput", type: "bool",
            default: JSON::Any.new(true), advanced: true),
          Crysflow::Components::DSL.param("session_id", widget: "StrInput", type: "str",
            default: JSON::Any.new(""), advanced: true),
        ],
        outputs: [Crysflow::Components::DSL.output("message", "__output_message", ["Message"])],
        module_path: "Crysflow::Engine::ChatOutputComponent")
    end

    def __output_message(inputs : Inputs, sink : Proc(JSON::Any, Nil)) : PortValue
      inputs.first_edge("input_value") ||
        PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value", "")))
    end
  end

  # Text Input: same contract as Chat Input, non-chat flows.
  @[Crysflow::Components::Component]
  class TextInputComponent < Crysflow::Components::Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("text")

    def self.definition : Crysflow::Components::Definition
      Crysflow::Components::DSL.definition(
        name: "TextInput", display_name: "Text Input",
        description: "Get user text inputs.",
        icon: "Type", category: "Inputs & Outputs",
        base_classes: ["Message"],
        params: [
          Crysflow::Components::DSL.param("input_value", widget: "StrInput", type: "str",
            default: JSON::Any.new("")),
        ],
        outputs: [Crysflow::Components::DSL.output("text", "__output_text", ["Message"])],
        module_path: "Crysflow::Engine::TextInputComponent")
    end

    def __output_text(inputs : Inputs, sink : Proc(JSON::Any, Nil)) : PortValue
      PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value")))
    end
  end

  # Text Output: terminal pass-through for text flows.
  @[Crysflow::Components::Component]
  class TextOutputComponent < Crysflow::Components::Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("text")

    def self.definition : Crysflow::Components::Definition
      Crysflow::Components::DSL.definition(
        name: "TextOutput", display_name: "Text Output",
        description: "Display text output.",
        icon: "Type", category: "Inputs & Outputs",
        base_classes: ["Message"],
        params: [
          Crysflow::Components::DSL.handle("input_value", ["Message"], required: true),
        ],
        outputs: [Crysflow::Components::DSL.output("text", "__output_text", ["Message"])],
        module_path: "Crysflow::Engine::TextOutputComponent")
    end

    def __output_text(inputs : Inputs, sink : Proc(JSON::Any, Nil)) : PortValue
      inputs.first_edge("input_value") ||
        PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value", "")))
    end
  end

  # Echo LLM: a fake language model that echoes its input (streamed token by
  # token). Lets flows be demoed and specified without any network call.
  @[Crysflow::Components::Component]
  class EchoLLMComponent < Crysflow::Components::Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("out")

    def self.definition : Crysflow::Components::Definition
      Crysflow::Components::DSL.definition(
        name: "EchoLLM", display_name: "Echo LLM",
        description: "Echoes its input back, token chunk by token chunk (demo model).",
        icon: "AudioLines", category: "Models",
        base_classes: ["Message"],
        params: [
          Crysflow::Components::DSL.handle("input_value", ["Message"]),
        ],
        outputs: [Crysflow::Components::DSL.output("out", "__output_out", ["Message"])],
        module_path: "Crysflow::Engine::EchoLLMComponent")
    end

    def __output_out(inputs : Inputs, sink : Proc(JSON::Any, Nil)) : PortValue
      incoming = inputs.first_edge("input_value")
      text = incoming ? PortValue.project(incoming.value).as_s? : nil
      text ||= inputs.field_str("input_value", "")
      text.chars.each_slice(4) do |chunk|
        raise CancelledError.new if inputs.context.cancelled?

        sink.call(JSON::Any.new({"delta" => JSON::Any.new(chunk.join)}))
      end
      PortValue.new("Message", JSON::Any.new(text))
    end
  end

  # Engine registry: built-in component factories from the DSL registry,
  # after `Registry.boot!` ran (Server.configure). Falls back to fresh
  # starter factories for classes whose `register!` was not called yet
  # (unit specs that skip configure).
  def self.default_registry : Registry
    Crysflow::Components::Registry.boot!
    Crysflow::Components::Registry.engine_registry
  end
end
