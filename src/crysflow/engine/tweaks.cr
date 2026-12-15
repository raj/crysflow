require "json"

module Crysflow::Engine
  # Per-run parameter overrides (Langflow "tweaks"), IMPLEMENTATION_1_2.md §2.8.
  #
  # Shape: {"<node_id>": {"<field>": <value>}} — a dot path is also allowed
  # ("<field>.<nested>") to override hashes. Unknown node ids or fields are
  # rejected (typo protection). A secret field bound to a global variable can
  # never be overridden with a literal value.
  module Tweaks
    record Warning, node_id : String, field : String, message : String

    def self.parse(raw : JSON::Any?) : Hash(String, JSON::Any)
      return {} of String => JSON::Any unless raw

      obj = raw.as_h? || raise Crysflow::ValidationError.new("tweaks must be a JSON object keyed by node id")
      tweaks = {} of String => JSON::Any
      obj.each do |node_id, value|
        tweaks[node_id] = value
      end
      tweaks
    end

    # Validates the raw tweaks against the graph and returns parsed overrides.
    # `warnings` collects ignored secret overrides.
    def self.validate(
      graph : Crysflow::Flow::Graph,
      raw : Hash(String, JSON::Any),
      warnings : Array(Warning) = [] of Warning,
    ) : Hash(String, Hash(String, JSON::Any))
      parsed = {} of String => Hash(String, JSON::Any)
      raw.each do |node_id, value|
        node = graph.node(node_id)
        unless node
          raise Crysflow::ValidationError.new("tweak references unknown node #{node_id.inspect}")
        end
        overrides = value.as_h? ||
                    raise Crysflow::ValidationError.new("tweaks for node #{node_id} must be a JSON object")
        result = {} of String => JSON::Any
        overrides.each do |path, override_value|
          field_name = path.split(".", 2)[0]
          field = node.field(field_name)
          unless field
            raise Crysflow::ValidationError.new("tweak references unknown field #{path.inspect} on node #{node_id}")
          end
          if field.global_variable
            warnings << Warning.new(node_id, field_name,
              "secret override ignored: field #{field_name} is bound to global variable #{field.global_variable.inspect}")
            next
          end
          result[path] = override_value
        end
        parsed[node_id] = result
      end
      parsed
    end

    # Applies validated overrides for one node onto its resolved fields.
    # Dot paths write into nested objects; a missing intermediate object is created.
    def self.apply(
      node_id : String,
      fields : Hash(String, JSON::Any),
      overrides : Hash(String, JSON::Any)?,
    ) : Nil
      return unless overrides

      overrides.each do |path, value|
        parts = path.split(".")
        target = fields
        parts[0...-1].each do |part|
          current = target[part]?.try(&.as_h?) || {} of String => JSON::Any
          target[part] = JSON::Any.new(current)
          target = current
        end
        target[parts[-1]] = value
      end
      nil
    end

    # Validates raw tweaks and folds them into per-node overrides.
    def self.prepare(
      graph : Crysflow::Flow::Graph,
      raw : Hash(String, JSON::Any),
      warnings : Array(Warning) = [] of Warning,
    ) : Hash(String, Hash(String, JSON::Any))
      validate(graph, raw, warnings)
    end
  end
end
