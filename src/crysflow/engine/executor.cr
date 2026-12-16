require "json"

module Crysflow::Engine
  # Result of a successful run: terminal-node outputs (JSON projections)
  # keyed by node id, in graph order, plus wall duration.
  struct RunResult
    getter outputs : Hash(String, JSON::Any)
    getter duration : Time::Span

    def initialize(@outputs : Hash(String, JSON::Any), @duration : Time::Span)
    end

    def duration_ms : Int64
      duration.total_milliseconds.to_i64
    end
  end

  # Topological fiber executor (ADR-0003, IMPLEMENTATION_1_2.md §2.5).
  #
  # One task per (node, requested output): a node feeding several edges
  # from the same output executes once; distinct requested outputs execute
  # once each (v1 simplification for group_outputs components). Tasks run
  # in fibers bounded by a channel semaphore; a single scheduler fiber owns
  # the results map and decrements in-degrees as completions arrive.
  module Executor
    record Completion, key : Tuple(String, String), value : PortValue?, error : Exception?
    record Outcome, value : PortValue?, error : Exception?

    def self.execute(
      flow : Crysflow::Flow::Flow,
      registry : Registry,
      context : RunContext,
      max_concurrency : Int32? = nil,
      &sink : RunEvent ->
    ) : RunResult
      started = Time.monotonic
      emit = locked_emitter(sink)
      terminal_emitted = false

      begin
        Crysflow::Flow::Validator.validate!(flow,
          known_components: registry.keys.to_set,
          known_variables: context.variables.keys.to_set)

        emit.call(RunEvent.new(RunEvent::Kind::RunStarted, context.run_id,
          data: RunEvent.obj({
            "flow_id"    => JSON::Any.new(flow.id || context.flow_id),
            "session_id" => context.session_id ? JSON::Any.new(context.session_id) : JSON::Any.new(nil),
          })))

        outputs = run_graph(flow, registry, context, emit, max_concurrency)
        duration = Time.monotonic - started
        emit.call(RunEvent.new(RunEvent::Kind::RunCompleted, context.run_id,
          data: RunEvent.obj({
            "outputs"     => JSON::Any.new(outputs),
            "duration_ms" => JSON::Any.new(duration.total_milliseconds.to_i64),
          })))
        terminal_emitted = true
        RunResult.new(outputs, duration)
      rescue ex : CancelledError
        context.cancel
        emit.call(RunEvent.new(RunEvent::Kind::RunCancelled, context.run_id)) unless terminal_emitted
        raise ex
      rescue ex : Crysflow::Error
        emit.call(failure_event(ex, context)) unless terminal_emitted
        raise ex
      rescue ex : Exception
        wrapped = Crysflow::UpstreamError.new(ex.message || "run failed", {
          "cause" => JSON::Any.new(ex.class.name),
        })
        emit.call(failure_event(wrapped, context)) unless terminal_emitted
        raise wrapped
      end
    end

    private def self.failure_event(error : Crysflow::Error, context : RunContext) : RunEvent
      RunEvent.new(RunEvent::Kind::RunFailed, context.run_id,
        data: RunEvent.obj({
          "error" => JSON::Any.new({
            "type"    => JSON::Any.new(error.error_type),
            "message" => JSON::Any.new(error.message || "run failed"),
            "details" => JSON::Any.new(error.details),
          }),
        }))
    end

    # Serializes sink calls: many vertex fibers emit concurrently.
    private def self.locked_emitter(sink : Proc(RunEvent, Nil)) : Proc(RunEvent, Nil)
      lock = Channel(Nil).new(1)
      lock.send(nil)
      ->(event : RunEvent) do
        lock.receive
        begin
          sink.call(event)
        ensure
          lock.send(nil)
        end
        nil
      end
    end

    private def self.run_graph(
      flow : Crysflow::Flow::Flow,
      registry : Registry,
      context : RunContext,
      emit : Proc(RunEvent, Nil),
      max_concurrency : Int32?,
    ) : Hash(String, JSON::Any)
      graph = flow.graph

      # Tasks: one per (node, requested output).
      requested = {} of String => Array(String)
      graph.nodes.each do |node|
        outs = graph.outgoing(node.id).map(&.source_handle.name).uniq
        if outs.empty?
          outs = [node.selected_output || node.outputs.first?.try(&.name) || ""]
        end
        requested[node.id] = outs
      end

      indegree = {} of Tuple(String, String) => Int32
      dependents = Hash(Tuple(String, String), Array(Tuple(String, String))).new { |h, k| h[k] = [] of Tuple(String, String) }
      requested.each do |node_id, outs|
        outs.each do |out_name|
          key = {node_id, out_name}
          deps = graph.incoming(node_id).map { |e| {e.source, e.source_handle.name} }.uniq
          indegree[key] = deps.size
          deps.each { |dep| dependents[dep] << key }
        end
      end

      results = {} of Tuple(String, String) => PortValue
      done = Channel(Completion).new(indegree.size)
      limit = concurrency_limit(graph, max_concurrency)
      semaphore = Channel(Nil).new(limit)
      limit.times { semaphore.send(nil) }

      spawn_task = ->(key : Tuple(String, String)) do
        node_id = key[0]
        output_name = key[1]
        node = graph.node(node_id) || raise Crysflow::UpstreamError.new("unknown node #{node_id}")
        # Inputs are built inside the task fiber, after every dependency has
        # completed (results are published by then).
        spawn do
          completion = run_task(key, node, output_name, graph, results, context, registry, emit, semaphore)
          done.send(completion)
        end
      end

      indegree.each do |key, degree|
        spawn_task.call(key) if degree == 0
      end

      remaining = indegree.size
      while remaining > 0
        raise CancelledError.new if context.cancelled?
        if context.expired?
          raise Crysflow::UpstreamError.new(
            "run exceeded its deadline",
            {"timeout_ms" => JSON::Any.new(context.timeout.try(&.total_milliseconds.to_i64) || 0)})
        end

        completion = await_completion(done, context, graph)
        if error = completion.error
          context.cancel
          raise wrap_vertex_error(error, completion.key, graph)
        end

        results[completion.key] = completion.value.not_nil!
        remaining -= 1

        dependents[completion.key].each do |dependent|
          indegree[dependent] -= 1
          spawn_task.call(dependent) if indegree[dependent] == 0
        end
      end

      outputs = {} of String => JSON::Any
      graph.nodes.each do |node|
        next unless graph.outgoing(node.id).empty?

        key = {node.id, requested[node.id][0]}
        if value = results[key]?
          outputs[node.id] = value.to_json_value
        end
      end
      outputs
    end

    private def self.concurrency_limit(graph : Crysflow::Flow::Graph, override : Int32?) : Int32
      from_env = ENV["CRYSFLOW_MAX_VERTEX_CONCURRENCY"]?.try(&.to_i?)
      limit = override || from_env || 8
      limit = 1 if limit < 1
      # A channel semaphore needs a capacity; more than the task count is wasted.
      Math.min(limit, Math.max(graph.nodes.size, 1))
    end

    private def self.build_edge_inputs(
      graph : Crysflow::Flow::Graph,
      node : Crysflow::Flow::Node,
      results : Hash(Tuple(String, String), PortValue),
    ) : Hash(String, Array(PortValue))
      grouped = Hash(String, Array(PortValue)).new { |h, k| h[k] = [] of PortValue }
      graph.edges.each do |edge|
        next unless edge.target == node.id

        grouped[edge.target_handle.name] << results[{edge.source, edge.source_handle.name}]
      end
      grouped
    end

    private def self.run_task(
      key : Tuple(String, String),
      node : Crysflow::Flow::Node,
      output_name : String,
      graph : Crysflow::Flow::Graph,
      results : Hash(Tuple(String, String), PortValue),
      context : RunContext,
      registry : Registry,
      emit : Proc(RunEvent, Nil),
      semaphore : Channel(Nil),
    ) : Completion
      acquired = false
      completion : Completion
      begin
        acquire_semaphore(semaphore, context)
        acquired = true
        edge_inputs = build_edge_inputs(graph, node, results)
        inputs = VertexRunner.resolve_inputs(node, edge_inputs, context)

        # Frozen vertex: serve the cached value without executing (ADR-0003).
        flow_id = context.flow_id
        if (cache = context.freeze_cache) && node.frozen_effective?(graph)
          cache_key = cache.key_for(flow_id, node, inputs)
          if cached = cache.fetch(cache_key)
            emit.call(RunEvent.new(RunEvent::Kind::VertexStarted, context.run_id, vertex_id: node.id,
              data: RunEvent.obj({
                "component" => JSON::Any.new(node.type),
                "inputs"    => JSON::Any.new({} of String => JSON::Any),
              })))
            emit.call(RunEvent.new(RunEvent::Kind::VertexCompleted, context.run_id, vertex_id: node.id,
              data: RunEvent.obj({
                "output_type" => JSON::Any.new(cached.type),
                "output"      => cached.to_json_value,
                "duration_ms" => JSON::Any.new(0),
                "frozen"      => JSON::Any.new(true),
              })))
            completion = Completion.new(key, cached, nil)
          else
            value = run_with_timeout(node, context) do
              VertexRunner.call(node, output_name, inputs, context, registry, emit)
            end
            cache.store(cache_key, value)
            completion = Completion.new(key, value, nil)
          end
        else
          value = run_with_timeout(node, context) do
            VertexRunner.call(node, output_name, inputs, context, registry, emit)
          end
          completion = Completion.new(key, value, nil)
        end
      rescue ex
        completion = Completion.new(key, nil, ex)
      end
      semaphore.send(nil) if acquired
      completion
    end

    private def self.acquire_semaphore(semaphore : Channel(Nil), context : RunContext) : Nil
      select
      when _ = semaphore.receive
      when _ = context.cancel_channel.receive
        raise CancelledError.new
      end
    rescue ex : Channel::ClosedError
      raise CancelledError.new if context.cancelled?

      raise ex
    end

    # Runs `block` in a child fiber when `context.timeout` is set.
    #
    # IMPORTANT (documented limitation): Crystal fibers cannot be killed.
    # On timeout/cancellation we raise in the OUTER fiber, but the inner
    # work keeps running until it cooperatively observes cancellation —
    # and the caller (`run_task`) deliberately does NOT release the
    # concurrency slot until the inner fiber truly finishes, so the
    # advertised concurrency limit is never violated by orphaned work.
    # Components that ignore cancellation can therefore outlive a timed-out
    # vertex; providers/tools should honor `context.cancelled?` (the LLM
    # behavior and Delay do; raw HTTP calls rely on socket timeouts from
    # `langchain_config`).
    private def self.run_with_timeout(node : Crysflow::Flow::Node, context : RunContext, &block : -> PortValue) : PortValue
      timeout = context.timeout
      return yield unless timeout

      inner = Channel(Outcome).new(1)
      work = block
      spawn do
        begin
          inner.send(Outcome.new(work.call, nil))
        rescue ex
          inner.send(Outcome.new(nil, ex))
        end
      end

      outcome : Outcome? = nil
      timed_out = false
      cancelled = false

      select
      when received = inner.receive
        outcome = received
      when timeout(timeout)
        timed_out = true
      when _ = context.cancel_channel.receive
        cancelled = true
      end

      if timed_out || cancelled
        # Wait for the orphaned work to actually finish (it observes
        # cancellation cooperatively); only then may the caller release
        # the semaphore slot. Its result is discarded.
        loop do
          select
          when received = inner.receive
            outcome = received
            break
          when timeout(100.milliseconds)
          end
        end
        if timed_out && !cancelled
          raise Crysflow::UpstreamError.new(
            "vertex #{node.id} timed out after #{timeout.not_nil!.total_seconds}s",
            {"vertex_id" => JSON::Any.new(node.id), "timeout_ms" => JSON::Any.new(timeout.not_nil!.total_milliseconds.to_i64)})
        end
        raise CancelledError.new
      end

      result = outcome.not_nil!
      if error = result.error
        raise error
      end
      result.value.not_nil!
    rescue ex : Channel::ClosedError
      raise CancelledError.new if context.cancelled?

      raise ex
    end

    private def self.await_completion(
      done : Channel(Completion),
      context : RunContext,
      graph : Crysflow::Flow::Graph,
    ) : Completion
      select
      when completion = done.receive
        completion
      when _ = context.cancel_channel.receive
        raise CancelledError.new
      end
    rescue ex : Channel::ClosedError
      raise CancelledError.new if context.cancelled?

      raise ex
    end

    private def self.wrap_vertex_error(
      error : Exception,
      key : Tuple(String, String),
      graph : Crysflow::Flow::Graph,
    ) : Crysflow::Error
      return error if error.is_a?(CancelledError)
      return error if error.is_a?(Crysflow::UpstreamError)

      node = graph.node(key[0])
      Crysflow::UpstreamError.new(
        "vertex #{key[0]}#{node ? " (#{node.type})" : ""} failed: #{error.message}",
        {
          "vertex_id" => JSON::Any.new(key[0]),
          "component" => JSON::Any.new(node.try(&.type) || ""),
          "output"    => JSON::Any.new(key[1]),
        })
    end
  end
end
