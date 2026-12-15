require "json"

module Crysflow::Components
  # Agent: lib ToolCallingAgent over a connected model, tools and memory.
  @[Crysflow::Components::Component]
  class AgentComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("message")

    def self.definition : Definition
      DSL.definition(
        name: "Agent", display_name: "Agent",
        description: "Tool-calling agent (ReAct loop) over a model, tools and memory.",
        icon: "Bot", category: "Agents",
        base_classes: ["Message"],
        params: [
          DSL.handle("input_value", ["Message"], required: true, display_name: "Input"),
          DSL.handle("llm", ["LanguageModel"], required: true),
          DSL.handle("tools", ["Tool"], list: true),
          DSL.handle("memory", ["Memory"]),
          DSL.param("system_prompt", widget: "PromptInput", type: "prompt",
            default: JSON::Any.new("You are a concise and accurate assistant."), multiline: true),
          DSL.param("max_iterations", widget: "IntInput", type: "int",
            default: JSON::Any.new(10), advanced: true),
          DSL.param("default_tools", widget: "StrInput", type: "str",
            default: JSON::Any.new("calculator"), advanced: true,
            info: "Comma-separated built-in tools added when none are connected."),
        ],
        outputs: [DSL.output("message", "__output_message", ["Message"])],
        module_path: "Crysflow::Components::AgentComponent")
    end

    def __output_message(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      model = model_from(inputs)
      tools = collect_tools(inputs)
      history = history_from(inputs)

      agent = LangChain::Agents::ToolCallingAgent.new(
        model: model,
        tools: tools,
        history: history,
        max_iterations: inputs.field_int("max_iterations", 10),
      )

      prompt = Support.incoming_text(inputs, "input_value")
      system = inputs.field_str("system_prompt")
      config = inputs.context.langchain_config

      final = agent.run_stream(prompt, system.empty? ? nil : system, config) do |event|
        case event.kind
        when .text_delta?
          if delta = event.delta
            sink.call(JSON::Any.new({"delta" => JSON::Any.new(delta)}))
          end
        when .tool_call_requested?
          if call = event.tool_call
            sink.call(JSON::Any.new({
              "tool_call" => JSON::Any.new({
                "id"        => JSON::Any.new(call.id),
                "name"      => JSON::Any.new(call.function.name),
                "arguments" => JSON::Any.new(call.function.arguments),
              }),
            }))
          end
        when .tool_result?
          if call = event.tool_call
            sink.call(JSON::Any.new({
              "tool_result" => JSON::Any.new({
                "id"      => JSON::Any.new(call.id),
                "name"    => JSON::Any.new(call.function.name),
                "content" => JSON::Any.new(event.tool_result || ""),
                "error"   => JSON::Any.new(event.tool_error?),
              }),
            }))
          end
        else
          # final / other kinds: nothing to relay (final returns below)
        end
      end

      Crysflow::Engine::PortValue.new("Message", final)
    end

    private def model_from(inputs : Crysflow::Engine::Inputs) : LangChain::Core::BaseChatModel
      value = inputs.first_edge("llm") ||
              raise Crysflow::UpstreamError.new("Agent requires a connected Language Model")
      runtime = value.value
      case runtime
      when LangChain::Core::BaseChatModel then runtime
      else
        raise Crysflow::UpstreamError.new("Agent 'llm' port received #{value.type}, expected LanguageModel")
      end
    end

    private def collect_tools(inputs : Crysflow::Engine::Inputs) : LangChain::Core::ToolRegistry
      registry = LangChain::Core::ToolRegistry.new
      inputs.edge_values("tools").each do |value|
        case runtime = value.value
        when LangChain::Core::Tool
          registry.register(runtime)
        when Crysflow::Engine::ToolSetHandle
          runtime.tools.each { |tool| registry.register(tool) }
        end
      end
      if registry.tools.empty?
        inputs.field_str("default_tools", "calculator").split(",").each do |name|
          case name.strip
          when "calculator" then registry.register(CalculatorTool.new)
          end
        end
      end
      registry
    end

    private def history_from(inputs : Crysflow::Engine::Inputs) : LangChain::Memory::BaseChatHistory?
      value = inputs.first_edge("memory") || return nil
      runtime = value.value
      runtime.is_a?(LangChain::Memory::BaseChatHistory) ? runtime : nil
    end
  end

  # Loop: run its body logic over a list, bounded iterations.
  @[Crysflow::Components::Component]
  class LoopComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("output")

    def self.definition : Definition
      DSL.definition(
        name: "Loop", display_name: "Loop",
        description: "Iterate over a list of items with a bounded number of iterations.",
        icon: "Repeat", category: "Flow Utilities",
        base_classes: ["Data", "Message"],
        params: [
          DSL.handle("input_value", ["Data", "JSON", "Message"], required: true),
          DSL.param("max_iterations", widget: "IntInput", type: "int",
            default: JSON::Any.new(10), advanced: true),
        ],
        outputs: [DSL.output("output", "__output_output", ["Data"])],
        module_path: "Crysflow::Components::LoopComponent")
    end

    def __output_output(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      items = [] of JSON::Any
      inputs.edge_values("input_value").each do |value|
        json = value.to_json_value
        if arr = json.as_a?
          items.concat(arr)
        else
          items << json
        end
      end
      limit = inputs.field_int("max_iterations", 10)
      limit = 0 if limit < 0
      items = items.first(limit)
      Crysflow::Engine::PortValue.new("Data", JSON::Any.new(items))
    end
  end

  # Conditional Router: branch on a JSON/text condition.
  @[Crysflow::Components::Component]
  class ConditionalComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("true_branch", "false_branch")

    def self.definition : Definition
      DSL.definition(
        name: "ConditionalRouter", display_name: "Conditional Router",
        description: "Route a value to the true or false branch based on a condition.",
        icon: "Split", category: "Flow Utilities",
        base_classes: ["Data", "Message", "JSON"],
        params: [
          DSL.handle("input_value", ["Message", "Data", "JSON"], required: true),
          DSL.param("condition", widget: "StrInput", type: "str", required: true,
            default: JSON::Any.new("text contains 'error'"),
            info: "Forms: \"text contains 'x'\" | \"text equals 'x'\" | \"json.field == value\"."),
        ],
        outputs: [
          DSL.output("true_branch", "__output_true_branch", ["Data", "Message", "JSON"], group_outputs: true, display_name: "True"),
          DSL.output("false_branch", "__output_false_branch", ["Data", "Message", "JSON"], group_outputs: true, display_name: "False"),
        ],
        module_path: "Crysflow::Components::ConditionalComponent")
    end

    def __output_true_branch(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      branch(inputs, true)
    end

    def __output_false_branch(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      branch(inputs, false)
    end

    private def branch(inputs : Crysflow::Engine::Inputs, want_true : Bool) : Crysflow::Engine::PortValue
      condition = inputs.field_str("condition")
      result = evaluate(condition, inputs)
      incoming = inputs.first_edge("input_value") ||
                 Crysflow::Engine::PortValue.new("Data", JSON::Any.new(inputs.field_str("input_value", "")))
      if (result && want_true) || (!result && !want_true)
        incoming
      else
        Crysflow::Engine::PortValue.new(incoming.type, JSON::Any.new(nil))
      end
    end

    private def evaluate(condition : String, inputs : Crysflow::Engine::Inputs) : Bool
      text = Support.incoming_text(inputs, "input_value")
      if (m = condition.match(/\Atext contains\s+'(.*)'\z/))
        text.includes?(m[1])
      elsif (m = condition.match(/\Atext equals\s+'(.*)'\z/))
        text.strip == m[1]
      elsif (m = condition.match(/\Ajson\.(\w+)\s*(==|!=|contains)\s*(.*)\z/))
        evaluate_json(m[1], m[2], m[3], inputs)
      else
        raise Crysflow::UpstreamError.new("unsupported condition: #{condition.inspect} " \
                                          "(use \"text contains 'x'\", \"text equals 'x'\" or \"json.field == value\")")
      end
    end

    private def evaluate_json(field : String, op : String, raw_value : String, inputs : Crysflow::Engine::Inputs) : Bool
      json = inputs.first_edge("input_value").try(&.to_json_value)
      expected = raw_value.strip.gsub(/'\z/, "").gsub(/\A'/, "")
      actual = json.try { |j| j[field]? }
      lhs = actual.try(&.as_s?) || actual.try(&.to_json) || ""
      case op
      when "=="       then lhs == expected
      when "!="       then lhs != expected
      when "contains" then lhs.includes?(expected)
      else                 false
      end
    end
  end

  # Merge/Join: concatenate list inputs, or join texts with a separator.
  @[Crysflow::Components::Component]
  class MergeComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("output")

    def self.definition : Definition
      DSL.definition(
        name: "Merge", display_name: "Merge",
        description: "Merge several list inputs into one, or join texts with a separator.",
        icon: "Combine", category: "Flow Utilities",
        base_classes: ["Data", "Message"],
        params: [
          DSL.handle("inputs", ["Data", "JSON", "Message"], list: true, required: true),
          DSL.param("mode", widget: "DropdownInput", type: "str",
            default: JSON::Any.new("concat"), options: ["concat", "join"]),
          DSL.param("separator", widget: "StrInput", type: "str",
            default: JSON::Any.new("\n"), advanced: true),
        ],
        outputs: [DSL.output("output", "__output_output", ["Data"])],
        module_path: "Crysflow::Components::MergeComponent")
    end

    def __output_output(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      values = inputs.edge_values("inputs")
      if inputs.field_str("mode", "concat") == "join"
        text = values.map { |v| Support.message_text(v) }.join(inputs.field_str("separator", "\n"))
        Crysflow::Engine::PortValue.new("Data", JSON::Any.new(text))
      else
        merged = [] of JSON::Any
        values.each do |value|
          json = value.to_json_value
          if arr = json.as_a?
            merged.concat(arr)
          else
            merged << json
          end
        end
        Crysflow::Engine::PortValue.new("Data", JSON::Any.new(merged))
      end
    end
  end

  # Delay: pause the flow (rate-limit friendliness), cancellation aware.
  @[Crysflow::Components::Component]
  class DelayComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("output")

    def self.definition : Definition
      DSL.definition(
        name: "Delay", display_name: "Delay",
        description: "Pause for a number of milliseconds before passing the value through.",
        icon: "Timer", category: "Flow Utilities",
        base_classes: ["Data", "Message", "JSON"],
        params: [
          DSL.handle("input_value", ["Message", "Data", "JSON"], required: true),
          DSL.param("delay_ms", widget: "IntInput", type: "int",
            default: JSON::Any.new(1000)),
        ],
        outputs: [DSL.output("output", "__output_output", ["Data", "Message", "JSON"])],
        module_path: "Crysflow::Components::DelayComponent")
    end

    def __output_output(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      ms = inputs.field_int("delay_ms", 1000)
      deadline = Time.monotonic + ms.milliseconds
      while Time.monotonic < deadline
        raise Crysflow::Engine::CancelledError.new if inputs.context.cancelled?

        sleep(Math.min(25.milliseconds, deadline - Time.monotonic))
      end
      inputs.first_edge("input_value") ||
        Crysflow::Engine::PortValue.new("Data", JSON::Any.new(inputs.field_str("input_value", "")))
    end
  end
end
