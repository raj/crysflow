require "digest/sha256"
require "json"

module Crysflow::Engine
  # Frozen-vertex cache (IMPLEMENTATION_1_2.md §2.7). The key binds the flow,
  # the vertex, the node definition and the resolved inputs, so any change
  # on either side busts the entry. In-memory in §2; persisted in §11.
  class FreezeCache
    getter store : Hash(String, PortValue)

    def initialize(@store : Hash(String, PortValue) = {} of String => PortValue)
    end

    def key_for(flow_id : String, node : Crysflow::Flow::Node, inputs : Inputs) : String
      Digest::SHA256.hexdigest(
        "#{flow_id}\n#{node.id}\n#{definition_digest(node)}\n#{inputs_digest(inputs)}"
      )
    end

    def fetch(key : String) : PortValue?
      store[key]?
    end

    def store(key : String, value : PortValue) : Nil
      store[key] = value
      nil
    end

    def clear : Nil
      store.clear
      nil
    end

    def has_key?(key : String) : Bool
      store.has_key?(key)
    end

    # Hash of the canonical definition (template values + outputs order),
    # excluding volatile canvas state (position, frozen flag).
    def definition_digest(node : Crysflow::Flow::Node) : String
      snapshot = {
        "type"         => JSON::Any.new(node.type),
        "display_name" => JSON::Any.new(node.display_name),
        "fields"       => JSON::Any.new(node.fields.keys.sort.map { |k| JSON::Any.new(k) }),
        "outputs"      => JSON::Any.new(node.outputs.map { |o| JSON::Any.new("#{o.name}:#{o.method}:#{o.types.join(",")}") }),
      }
      values = {} of String => JSON::Any
      node.fields.each_value do |field|
        values[field.name] = field.value || JSON::Any.new(nil)
      end
      snapshot["values"] = JSON::Any.new(values)
      Digest::SHA256.hexdigest(JSON::Any.new(snapshot).to_json)
    end

    private def inputs_digest(inputs : Inputs) : String
      fields = {} of String => JSON::Any
      inputs.fields.keys.sort.each { |k| fields[k] = inputs.fields[k] }
      edges = {} of String => JSON::Any
      inputs.edges.keys.sort.each do |k|
        edges[k] = JSON::Any.new(inputs.edges[k].map(&.to_json_value))
      end
      Digest::SHA256.hexdigest(JSON::Any.new({"fields" => JSON::Any.new(fields), "edges" => JSON::Any.new(edges)}).to_json)
    end
  end

  # Effective frozen set for a node: Langflow semantics freeze the node and
  # everything upstream of it. Cycle-safe (validated graphs are acyclic).
  module Freeze
    def self.effective?(node : Crysflow::Flow::Node, graph : Crysflow::Flow::Graph) : Bool
      return true if node.frozen

      upstream_frozen?(node, graph, Set{node.id})
    end

    private def self.upstream_frozen?(
      node : Crysflow::Flow::Node,
      graph : Crysflow::Flow::Graph,
      seen : Set(String),
    ) : Bool
      graph.incoming(node.id).each do |edge|
        source = graph.node(edge.source)
        next unless source
        return true if source.frozen
        next if seen.includes?(source.id)

        seen.add(source.id)
        return true if upstream_frozen?(source, graph, seen)
      end
      false
    end
  end
end
