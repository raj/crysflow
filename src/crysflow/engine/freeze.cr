require "digest/sha256"
require "json"
require "mutex"

module Crysflow::Engine
  # Frozen-vertex cache (IMPLEMENTATION_1_2.md §2.7). The key binds the flow,
  # the vertex, the node definition and the resolved inputs, so any change
  # on either side busts the entry. Bounded (LRU-ish: oldest evicted first)
  # and mutex-guarded for concurrent runs; in-memory in §2, persisted in §11.
  class FreezeCache
    MAX_ENTRIES = 512

    getter store : Hash(String, PortValue)

    def initialize(@store : Hash(String, PortValue) = {} of String => PortValue)
      @mutex = Mutex.new
      @order = [] of String
    end

    def key_for(flow_id : String, node : Crysflow::Flow::Node, inputs : Inputs) : String
      Digest::SHA256.hexdigest(
        "#{flow_id}\n#{node.id}\n#{definition_digest(node)}\n#{inputs_digest(inputs)}"
      )
    end

    def fetch(key : String) : PortValue?
      @mutex.synchronize { store[key]? }
    end

    def store(key : String, value : PortValue) : Nil
      @mutex.synchronize do
        unless @store.has_key?(key)
          @order << key
          while @store.size >= MAX_ENTRIES && !@order.empty?
            oldest = @order.shift
            @store.delete(oldest)
          end
        end
        @store[key] = value
      end
      nil
    end

    def clear : Nil
      @mutex.synchronize do
        store.clear
        @order.clear
      end
      nil
    end

    def has_key?(key : String) : Bool
      @mutex.synchronize { store.has_key?(key) }
    end

    # Hash of the canonical definition (full template: values, widgets,
    # types, bindings; outputs; metadata incl. code + runtime), excluding
    # volatile canvas state (position, frozen flag, selection).
    def definition_digest(node : Crysflow::Flow::Node) : String
      snapshot = {} of String => JSON::Any
      snapshot["type"] = JSON::Any.new(node.type)
      snapshot["display_name"] = JSON::Any.new(node.display_name)
      snapshot["metadata_module"] = JSON::Any.new(node.metadata.module)
      snapshot["metadata_runtime"] = JSON::Any.new(node.metadata.runtime)
      snapshot["metadata_code_hash"] = JSON::Any.new(node.metadata.code_hash)
      snapshot["code"] = JSON::Any.new(node.code) if node.code

      fields = {} of String => JSON::Any
      node.fields.each do |fname, field|
        fields[fname] = JSON::Any.new({
          "widget"          => field.widget ? JSON::Any.new(field.widget) : JSON::Any.new(nil),
          "type"            => JSON::Any.new(field.type),
          "input_types"     => field.input_types ? JSON::Any.new(field.input_types.not_nil!.map { |t| JSON::Any.new(t) }) : JSON::Any.new(nil),
          "value"           => field.value || JSON::Any.new(nil),
          "global_variable" => field.global_variable ? JSON::Any.new(field.global_variable) : JSON::Any.new(nil),
          "required"        => JSON::Any.new(field.required),
          "list"            => JSON::Any.new(field.list),
          "tool_mode"       => JSON::Any.new(field.tool_mode),
        })
      end
      snapshot["fields"] = JSON::Any.new(fields)
      snapshot["outputs"] = JSON::Any.new(node.outputs.map { |o| JSON::Any.new("#{o.name}:#{o.method}:#{o.types.join(",")}:#{o.group_outputs}") })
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
