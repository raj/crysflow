require "json"

module Crysflow::Engine
  # Chat Input: exposes the run's input value as a Message port value.
  class ChatInputComponent < Component
    def definition : JSON::Any
      JSON::Any.new({"name" => JSON::Any.new("ChatInput")})
    end

    def execute(inputs : Inputs, output : String, sink : Proc(JSON::Any, Nil)) : PortValue
      text = inputs.field_str("input_value")
      # Tweaks land in fields["input_value"]; routes put the run payload there.
      PortValue.new("Message", JSON::Any.new(text))
    end
  end

  # Chat Output: passes its incoming edge value through as the terminal output.
  class ChatOutputComponent < Component
    def definition : JSON::Any
      JSON::Any.new({"name" => JSON::Any.new("ChatOutput")})
    end

    def execute(inputs : Inputs, output : String, sink : Proc(JSON::Any, Nil)) : PortValue
      incoming = inputs.first_edge("input_value")
      if incoming
        incoming
      else
        PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value", "")))
      end
    end
  end

  # Text Input: same contract as Chat Input, non-chat flows.
  class TextInputComponent < Component
    def definition : JSON::Any
      JSON::Any.new({"name" => JSON::Any.new("TextInput")})
    end

    def execute(inputs : Inputs, output : String, sink : Proc(JSON::Any, Nil)) : PortValue
      PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value")))
    end
  end

  # Text Output: terminal pass-through for text flows.
  class TextOutputComponent < Component
    def definition : JSON::Any
      JSON::Any.new({"name" => JSON::Any.new("TextOutput")})
    end

    def execute(inputs : Inputs, output : String, sink : Proc(JSON::Any, Nil)) : PortValue
      incoming = inputs.first_edge("input_value")
      incoming || PortValue.new("Message", JSON::Any.new(inputs.field_str("input_value", "")))
    end
  end

  # Echo LLM: a fake language model that echoes its input (streamed token by
  # token). Lets flows be demoed and specified without any network call.
  class EchoLLMComponent < Component
    def definition : JSON::Any
      JSON::Any.new({"name" => JSON::Any.new("EchoLLM")})
    end

    def execute(inputs : Inputs, output : String, sink : Proc(JSON::Any, Nil)) : PortValue
      incoming = inputs.first_edge("input_value")
      text = incoming ? PortValue.project(incoming.value).as_s? : nil
      text ||= inputs.field_str("input_value", "")
      text.chars.each_slice(4) do |chunk|
        chunk = chunk.join
        raise CancelledError.new if inputs.context.cancelled?

        sink.call(JSON::Any.new({"delta" => JSON::Any.new(chunk)}))
      end
      PortValue.new("Message", JSON::Any.new(text))
    end
  end

  # Built-in component factories (the full registry DSL lands in §3; the
  # starter set below is enough to run the first flows end-to-end).
  def self.default_registry : Registry
    {
      "ChatInput"  => -> { ChatInputComponent.new.as(Component) },
      "ChatOutput" => -> { ChatOutputComponent.new.as(Component) },
      "TextInput"  => -> { TextInputComponent.new.as(Component) },
      "TextOutput" => -> { TextOutputComponent.new.as(Component) },
      "EchoLLM"    => -> { EchoLLMComponent.new.as(Component) },
    }
  end
end
