require "json"

module Crysflow::Engine
  # Executes one vertex (IMPLEMENTATION_1_2.md §2.6): resolves inputs
  # (field values, global variables), instantiates the component from the
  # registry, relays streaming events, enforces cancellation between deltas,
  # and times the call.
  module VertexRunner
    def self.resolve_inputs(
      node : Crysflow::Flow::Node,
      edge_inputs : Hash(String, Array(PortValue)),
      context : RunContext,
    ) : Inputs
      fields = {} of String => JSON::Any
      node.fields.each do |fname, field|
        # Connected handle fields receive their values through edges.
        next if edge_inputs.has_key?(fname) && !edge_inputs[fname].empty?

        if var = field.global_variable
          value = context.variables[var]?
          unless value
            raise Crysflow::UpstreamError.new(
              "missing global variable #{var.inspect} for field #{fname.inspect} of node #{node.id}",
              {"vertex_id" => JSON::Any.new(node.id), "global_variable" => JSON::Any.new(var)})
          end
          fields[fname] = JSON::Any.new(value)
        elsif field_value = field.value
          fields[fname] = field_value
        end
      end

      # Per-run tweaks override resolved values (secrets bound to variables
      # were already validated/filtered by Tweaks.validate).
      Tweaks.apply(node.id, fields, context.tweak_overrides[node.id]?)

      # Run-scoped snapshot of variables (no aliasing of the server hash).
      Inputs.new(context, fields: fields, edges: edge_inputs)
    end

    def self.call(
      node : Crysflow::Flow::Node,
      output_name : String,
      inputs : Inputs,
      context : RunContext,
      registry : Registry,
      emit : Proc(RunEvent, Nil),
    ) : PortValue
      factory = registry[node.type]?
      unless factory
        raise Crysflow::UpstreamError.new(
          "no component registered for type #{node.type.inspect}",
          {"vertex_id" => JSON::Any.new(node.id), "component" => JSON::Any.new(node.type)})
      end

      emit.call(RunEvent.new(RunEvent::Kind::VertexStarted, context.run_id, vertex_id: node.id,
        data: RunEvent.obj({
          "component" => JSON::Any.new(node.type),
          "inputs"    => inputs_summary(node, inputs),
        })))

      started = Time.monotonic
      component = factory.call
      wrapped_sink = ->(json : JSON::Any) {
        raise CancelledError.new if context.cancelled?

        if event = sink_event(json, node, context)
          emit.call(event)
        end
        nil
      }
      value = component.execute(inputs, output_name, wrapped_sink)
      duration_ms = (Time.monotonic - started).total_milliseconds.to_i64

      data = {
        "output_type" => JSON::Any.new(value.type),
        "output"      => value.to_json_value,
        "duration_ms" => JSON::Any.new(duration_ms),
      }
      if usage = usage_of(value)
        data["usage"] = usage
      end
      emit.call(RunEvent.new(RunEvent::Kind::VertexCompleted, context.run_id, vertex_id: node.id,
        data: RunEvent.obj(data)))
      value
    end

    # Secret-bound fields (password widgets, secret type, or a global
    # variable reference) are redacted from every event/log projection.
    private def self.inputs_summary(node : Crysflow::Flow::Node, inputs : Inputs) : JSON::Any
      fields = {} of String => JSON::Any
      inputs.fields.each do |k, v|
        if field = node.field(k)
          if field.type == "secret" || field.global_variable
            fields[k] = JSON::Any.new("•••")
            next
          end
        end
        fields[k] = v
      end
      edges = {} of String => JSON::Any
      inputs.edges.each do |k, values|
        edges[k] = JSON::Any.new(values.map { |pv| pv.to_json_value })
      end
      JSON::Any.new({"fields" => JSON::Any.new(fields), "edges" => JSON::Any.new(edges)})
    end

    private def self.sink_event(json : JSON::Any, node : Crysflow::Flow::Node, context : RunContext) : RunEvent?
      obj = json.as_h?
      return nil unless obj

      if delta = obj["delta"]?.try(&.as_s?)
        RunEvent.new(RunEvent::Kind::Token, context.run_id, vertex_id: node.id,
          data: RunEvent.obj({"delta" => JSON::Any.new(delta)}))
      elsif tool_call = obj["tool_call"]?
        RunEvent.new(RunEvent::Kind::ToolCall, context.run_id, vertex_id: node.id,
          data: tool_call.as_h? ? tool_call : RunEvent.obj({"value" => tool_call}))
      elsif tool_result = obj["tool_result"]?
        RunEvent.new(RunEvent::Kind::ToolResult, context.run_id, vertex_id: node.id,
          data: tool_result.as_h? ? tool_result : RunEvent.obj({"value" => tool_result}))
      end
    end

    private def self.usage_of(value : PortValue) : JSON::Any?
      runtime = value.value
      return nil unless runtime.is_a?(LangChain::Core::AIMessage)

      usage = runtime.usage
      return nil unless usage

      JSON::Any.new({
        "prompt_tokens"     => JSON::Any.new(usage.prompt_tokens),
        "completion_tokens" => JSON::Any.new(usage.completion_tokens),
        "total_tokens"      => JSON::Any.new(usage.total_tokens),
      })
    end
  end
end
