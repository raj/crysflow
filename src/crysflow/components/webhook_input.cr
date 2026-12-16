require "json"

module Crysflow::Components
  # Webhook Input: entrypoint whose value is the webhook POST body.
  # The run routes seed it like Chat/Text inputs (type ends with "Input").
  @[Crysflow::Components::Component]
  class WebhookInputComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("message")

    def self.definition : Definition
      DSL.definition(
        name: "WebhookInput", display_name: "Webhook Input",
        description: "Starts the flow from a webhook POST (JSON body becomes the message).",
        icon: "Webhook", category: "Inputs & Outputs",
        base_classes: ["Message", "Data", "JSON"],
        params: [
          DSL.param("input_value", widget: "MultilineInput", type: "json",
            default: JSON::Any.new("")),
        ],
        outputs: [DSL.output("message", "__output_message", ["Message", "JSON"])],
        module_path: "Crysflow::Components::WebhookInputComponent")
    end

    def __output_message(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      raw = inputs.field_str("input_value", "")
      Crysflow::Engine::PortValue.new("Message", JSON::Any.new(raw))
    end
  end
end
