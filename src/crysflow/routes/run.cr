require "json"

module Crysflow
  # POST /api/v1/validate, /api/v1/run/{id}, /api/v1/run/{id}/stream
  # (IMPLEMENTATION_1_2.md §2.9).
  module RunRoutes
    def self.body_json(env : HTTP::Server::Context) : JSON::Any
      raw = env.request.body.try { |body| body.gets_to_end }
      return JSON::Any.new({} of String => JSON::Any) if raw.nil? || raw.empty?

      JSON.parse(raw)
    rescue ex : JSON::ParseException
      raise Crysflow::BadRequestError.new("invalid JSON body: #{ex.message}")
    end

    def self.find_flow(env : HTTP::Server::Context) : Flow::Flow
      id = env.params.url["flow_id"]
      in_memory = Server.flow_store.get(id)
      return in_memory if in_memory

      repository = FlowRoutes.repository
      repository.get(id) ||
        (raise Crysflow::NotFoundError.new("flow #{id.inspect} not found"))
    end

    def self.build_context(flow : Flow::Flow, body : JSON::Any) : Engine::RunContext
      obj = body.as_h? || raise Crysflow::BadRequestError.new("run body must be a JSON object")
      session_id = obj["session_id"]?.try(&.as_s?)
      tweaks_raw = Crysflow::Engine::Tweaks.parse(obj["tweaks"]?)
      warnings = [] of Crysflow::Engine::Tweaks::Warning
      overrides = Crysflow::Engine::Tweaks.prepare(flow.graph, tweaks_raw, warnings)

      timeout_raw = obj["timeout_ms"]?.try(&.as_i64?)
      context = Engine::RunContext.new(
        flow_id: flow.id || flow.name,
        session_id: session_id,
        variables: GlobalVariables.snapshot_for(Server.database, GlobalVariables.required_names(flow)),
        timeout: timeout_raw ? timeout_raw.milliseconds : 10.minutes,
      )
      context.tweak_overrides = overrides

      # Langflow-style top-level input_value seeds Chat/Text Input nodes.
      if input_value = obj["input_value"]?.try(&.as_s?)
        flow.graph.nodes.each do |node|
          next unless node.type.ends_with?("Input")

          fields = context.tweak_overrides[node.id] ||= {} of String => JSON::Any
          fields["input_value"] = JSON::Any.new(input_value)
        end
      end
      context
    end
  end
end

# POST /api/v1/validate — body = a flow JSON document.
post "/api/v1/validate" do |env|
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  flow = Crysflow::Flow::Flow.from_json(body)
  issues = Crysflow::Flow::Validator.validate(flow,
    known_components: Crysflow::Engine.default_registry.keys.to_set,
    known_variables: Crysflow::GlobalVariables.snapshot_for(
      Crysflow::Server.database, Crysflow::GlobalVariables.required_names(flow)).keys.to_set)
  {
    "valid"  => JSON::Any.new(issues.none? { |i| i.error? }),
    "issues" => JSON::Any.new(issues.map { |i| JSON::Any.new(i.to_json_object) }),
  }.to_json
end

post "/api/v1/run/:flow_id" do |env|
  env.response.content_type = "application/json"
  flow = Crysflow::RunRoutes.find_flow(env)
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  body = Crysflow::RunRoutes.body_json(env)
  context = Crysflow::RunRoutes.build_context(flow, body)
  recorder = Crysflow::RunRecorder.new(Crysflow::Server.database, flow.id || flow.name,
    context.run_id, context.session_id)
  result = Crysflow::Engine::Executor.execute(
    flow, Crysflow::Engine.default_registry, context) { |ev| recorder.call(ev) }
  {
    "outputs"     => JSON::Any.new(result.outputs),
    "duration_ms" => JSON::Any.new(result.duration_ms),
    "run_id"      => JSON::Any.new(context.run_id),
  }.to_json
end

# Langflow-style streaming run: POST (with a JSON body), SSE response.
# Kemal's `sse` DSL registers GET only, so we drive EventStream directly.
post "/api/v1/run/:flow_id/stream" do |env|
  flow = Crysflow::RunRoutes.find_flow(env)
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  body = Crysflow::RunRoutes.body_json(env)
  context = Crysflow::RunRoutes.build_context(flow, body)

  stream = Kemal::EventStream.new(env.response)
  recorder = Crysflow::RunRecorder.new(Crysflow::Server.database, flow.id || flow.name,
    context.run_id, context.session_id)
  begin
    Crysflow::Engine::Executor.execute(
      flow, Crysflow::Engine.default_registry, context) do |event|
      recorder.call(event)
      stream.send(event.to_json)
    end
  rescue Crysflow::Error
    # The terminal run_failed/run_cancelled event was already streamed by
    # the executor; nothing else to write.
  end
  ""
end
