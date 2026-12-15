module Crysflow::Flow
  # One validation finding. Errors block execution; warnings are surfaced
  # in the editor but do not prevent a run.
  struct Issue
    enum Severity
      Error
      Warning
    end

    getter severity : Severity
    getter code : String
    getter message : String
    getter node_id : String?
    getter edge_id : String?

    def initialize(
      @severity : Severity,
      @code : String,
      @message : String,
      @node_id : String? = nil,
      @edge_id : String? = nil,
    )
    end

    def error? : Bool
      severity.error?
    end

    def to_json_object : Hash(String, JSON::Any)
      obj = {
        "severity" => JSON::Any.new(severity.to_s.downcase),
        "code"     => JSON::Any.new(code),
        "message"  => JSON::Any.new(message),
      }
      obj["node_id"] = JSON::Any.new(node_id) if node_id
      obj["edge_id"] = JSON::Any.new(edge_id) if edge_id
      obj
    end
  end

  # Semantic graph validation (IMPLEMENTATION_1_2.md §2.2), layered on top
  # of the structural JSON schema. Works from the flow's own snapshots;
  # optionally against a known-component set and known global variables.
  module Validator
    ENTRYPOINT_TYPES = %w[ChatInput TextInput WebhookInput FileInput]

    def self.validate(
      flow : Flow,
      known_components : Set(String)? = nil,
      known_variables : Set(String)? = nil,
    ) : Array(Issue)
      issues = [] of Issue
      graph = flow.graph
      nodes_by_id = graph.nodes.index_by(&.id)

      check_unknown_components(issues, graph, known_components)
      check_edges(issues, graph, nodes_by_id)
      check_required_fields(issues, graph)
      check_global_variables(issues, graph, known_variables)
      check_cycles(issues, graph, nodes_by_id)
      check_entrypoint(issues, graph)
      issues
    end

    # Raises ValidationError carrying every error-severity issue.
    def self.validate!(
      flow : Flow,
      known_components : Set(String)? = nil,
      known_variables : Set(String)? = nil,
    ) : Nil
      errors = validate(flow, known_components, known_variables).select(&.error?)
      return if errors.empty?

      details = {
        "issues" => JSON::Any.new(errors.map { |i| JSON::Any.new(i.to_json_object) }),
      }
      raise Crysflow::ValidationError.new(
        "flow validation failed with #{errors.size} error(s): #{errors.map(&.code).join(", ")}",
        details,
      )
    end

    private def self.check_unknown_components(issues : Array(Issue), graph : Graph, known : Set(String)?) : Nil
      return unless known

      graph.nodes.each do |node|
        next if known.includes?(node.type)

        issues << Issue.new(Issue::Severity::Error, "unknown_component",
          "unknown component type #{node.type.inspect} (node #{node.id})", node_id: node.id)
      end
    end

    private def self.check_edges(issues : Array(Issue), graph : Graph, nodes_by_id : Hash(String, Node)) : Nil
      graph.edges.each do |edge|
        source = nodes_by_id[edge.source]?
        target = nodes_by_id[edge.target]?

        unless source
          issues << Issue.new(Issue::Severity::Error, "dangling_edge",
            "edge #{edge.id} references unknown source node #{edge.source.inspect}", edge_id: edge.id)
          next
        end
        unless target
          issues << Issue.new(Issue::Severity::Error, "dangling_edge",
            "edge #{edge.id} references unknown target node #{edge.target.inspect}", edge_id: edge.id)
          next
        end

        unless source.output(edge.source_handle.name)
          issues << Issue.new(Issue::Severity::Error, "unknown_port",
            "node #{source.id} has no output named #{edge.source_handle.name.inspect}", node_id: source.id, edge_id: edge.id)
        end

        field = target.field(edge.target_handle.name)
        unless field
          issues << Issue.new(Issue::Severity::Error, "unknown_port",
            "node #{target.id} has no field named #{edge.target_handle.name.inspect}", node_id: target.id, edge_id: edge.id)
          next
        end

        accepted = field.input_types || [field.type]
        unless compatible?(edge.source_handle.types, accepted)
          issues << Issue.new(Issue::Severity::Error, "incompatible_types",
            "cannot connect #{edge.source_handle.types.join("|")} to #{field.name} (accepts #{accepted.join("|")})",
            node_id: target.id, edge_id: edge.id)
        end
      end

      # A non-list field may receive at most one edge.
      graph.edges.group_by { |e| {e.target, e.target_handle.name} }.each do |(target_id, field_name), grouped|
        next if grouped.size <= 1

        target = nodes_by_id[target_id]?
        next unless target

        field = target.field(field_name)
        next if field && field.list

        issues << Issue.new(Issue::Severity::Error, "multiple_inputs",
          "field #{field_name} of node #{target_id} receives #{grouped.size} edges but is not a list field",
          node_id: target_id)
      end
    end

    private def self.compatible?(source_types : Array(String), accepted : Array(String)) : Bool
      return true if source_types.includes?("other") || accepted.includes?("other")

      (source_types & accepted).any?
    end

    private def self.check_required_fields(issues : Array(Issue), graph : Graph) : Nil
      graph.nodes.each do |node|
        node.fields.each_value do |field|
          next unless field.required
          next if field.global_variable
          next if field.value_present?
          next if node.tool_mode && field.extra["tool_mode"]?.try(&.as_bool?)
          next if graph.incoming(node.id).any? { |e| e.target_handle.name == field.name }

          issues << Issue.new(Issue::Severity::Error, "required_missing",
            "required field #{field.name.inspect} of node #{node.id} has no value and no incoming edge",
            node_id: node.id)
        end
      end
    end

    private def self.check_global_variables(issues : Array(Issue), graph : Graph, known : Set(String)?) : Nil
      return unless known

      graph.nodes.each do |node|
        node.fields.each_value do |field|
          var = field.global_variable
          next unless var
          next if known.includes?(var)

          issues << Issue.new(Issue::Severity::Warning, "global_variable_missing",
            "field #{field.name} of node #{node.id} references unknown global variable #{var.inspect}",
            node_id: node.id)
        end
      end
    end

    private def self.check_cycles(issues : Array(Issue), graph : Graph, nodes_by_id : Hash(String, Node)) : Nil
      adjacency = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
      graph.edges.each do |edge|
        adjacency[edge.source] << edge.target if nodes_by_id.has_key?(edge.source) && nodes_by_id.has_key?(edge.target)
      end

      color = {} of String => Symbol # :white (absent) | :grey | :black
      reported = false

      # Iterative DFS with an explicit stack (no recursive proc typing).
      graph.nodes.each do |start_node|
        next if color.has_key?(start_node.id)

        stack_ids = [start_node.id]
        stack_index = [0]
        color[start_node.id] = :grey

        until stack_ids.empty?
          current = stack_ids[-1]
          children = adjacency[current]
          idx = stack_index[-1]

          if idx < children.size
            stack_index[-1] = idx + 1
            child = children[idx]
            case color[child]?
            when :grey
              unless reported
                issues << Issue.new(Issue::Severity::Error, "cycle",
                  "graph contains a cycle involving node #{child} (use a Loop component for iteration)",
                  node_id: child)
                reported = true
              end
            when :black
            else
              color[child] = :grey
              stack_ids << child
              stack_index << 0
            end
          else
            color[current] = :black
            stack_ids.pop
            stack_index.pop
          end
        end
      end
    end

    private def self.check_entrypoint(issues : Array(Issue), graph : Graph) : Nil
      return unless graph.nodes.empty?

      issues << Issue.new(Issue::Severity::Warning, "no_entrypoint",
        "flow has no nodes to run")
    end
  end
end

# A field counts as filled when it carries a non-empty value.
struct Crysflow::Flow::Field
  def value_present? : Bool
    value = @value
    return false unless value

    if str = value.as_s?
      !str.empty?
    else
      !value.raw.nil?
    end
  end
end
