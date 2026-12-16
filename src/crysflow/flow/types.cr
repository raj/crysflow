module Crysflow::Flow
  # Port data types — the "colors" of the editor. `Other` is Langflow's
  # catch-all for handle fields (their accepted types live in `input_types`).
  enum PortType
    Message
    LanguageModel
    Tool
    Memory
    Embeddings
    Data
    Table
    Json
    Other

    def to_s : String
      case self
      in .message?        then "Message"
      in .language_model? then "LanguageModel"
      in .tool?           then "Tool"
      in .memory?         then "Memory"
      in .embeddings?     then "Embeddings"
      in .data?           then "Data"
      in .table?          then "Table"
      in .json?           then "JSON"
      in .other?          then "other"
      end
    end

    def self.from_s(name : String) : PortType
      case name
      when "Message"       then Message
      when "LanguageModel" then LanguageModel
      when "Tool"          then Tool
      when "Memory"        then Memory
      when "Embeddings"    then Embeddings
      when "Data"          then Data
      when "Table"         then Table
      when "JSON"          then Json
      when "other"         then Other
      else
        raise Crysflow::ValidationError.new("unknown port type: #{name.inspect}")
      end
    end
  end

  # One template field of a component (parameter or handle input).
  struct Field
    getter name : String
    getter display_name : String
    getter widget : String?             # Langflow `_input_type`, e.g. "HandleInput"
    getter type : String                # "str", "int", "float", "bool", "other", "prompt", "secret", ...
    getter input_types : Array(String)? # accepted data types (handle fields)
    getter value : JSON::Any?
    getter global_variable : String? # secret sourced from a global variable
    getter required : Bool
    getter show : Bool
    getter advanced : Bool
    getter list : Bool
    getter options : Array(JSON::Any)?
    getter tool_mode : Bool
    getter extra : Hash(String, JSON::Any) # unknown keys, preserved verbatim

    def initialize(
      @name : String,
      display_name : String? = nil,
      @widget : String? = nil,
      @type : String = "str",
      @input_types : Array(String)? = nil,
      @value : JSON::Any? = nil,
      @global_variable : String? = nil,
      @required : Bool = false,
      @show : Bool = true,
      @advanced : Bool = false,
      @list : Bool = false,
      @options : Array(JSON::Any)? = nil,
      @tool_mode : Bool = false,
      @extra : Hash(String, JSON::Any) = {} of String => JSON::Any,
    )
      @display_name = display_name || name
    end
  end

  # One output of a component: a port plus the Crystal method producing it.
  struct Output
    getter name : String
    getter display_name : String
    getter method : String
    getter types : Array(String)
    getter selected : String?
    getter group_outputs : Bool
    getter tool_mode : Bool
    getter extra : Hash(String, JSON::Any)

    def initialize(
      @name : String,
      display_name : String? = nil,
      @method : String = "",
      @types : Array(String) = [] of String,
      @selected : String? = nil,
      @group_outputs : Bool = false,
      @tool_mode : Bool = false,
      @extra : Hash(String, JSON::Any) = {} of String => JSON::Any,
    )
      @display_name = display_name || name
    end
  end

  struct Position
    getter x : Float64
    getter y : Float64

    def initialize(@x : Float64, @y : Float64)
    end

    def self.zero : Position
      new(0.0, 0.0)
    end
  end

  struct Viewport
    getter x : Float64
    getter y : Float64
    getter zoom : Float64

    def initialize(@x : Float64 = 0.0, @y : Float64 = 0.0, @zoom : Float64 = 1.0)
    end
  end

  struct ComponentMetadata
    getter module : String
    getter code_hash : String
    getter runtime : String # "builtin" | "wasm" | "native-helper"

    def initialize(@module : String = "", @code_hash : String = "", @runtime : String = "builtin")
    end
  end

  # A component instance on the canvas (Langflow `genericNode`).
  class Node
    getter id : String
    getter type : String
    getter display_name : String
    getter description : String
    getter documentation : String
    getter icon : String
    getter base_classes : Array(String)
    getter position : Position
    getter measured_width : Float64?
    getter measured_height : Float64?
    getter fields : Hash(String, Field)
    getter field_order : Array(String)
    getter outputs : Array(Output)
    getter metadata : ComponentMetadata
    property frozen : Bool
    getter tool_mode : Bool
    getter edited : Bool
    getter minimized : Bool
    getter show_node : Bool
    getter code : String?
    getter selected_output : String?
    getter extra : Hash(String, JSON::Any)

    def initialize(
      @id : String,
      @type : String,
      @display_name : String,
      @description : String = "",
      @documentation : String = "",
      @icon : String = "",
      @base_classes : Array(String) = [] of String,
      @position : Position = Position.zero,
      @measured_width : Float64? = nil,
      @measured_height : Float64? = nil,
      @fields : Hash(String, Field) = {} of String => Field,
      @field_order : Array(String) = [] of String,
      @outputs : Array(Output) = [] of Output,
      @metadata : ComponentMetadata = ComponentMetadata.new,
      @frozen : Bool = false,
      @tool_mode : Bool = false,
      @edited : Bool = false,
      @minimized : Bool = false,
      @show_node : Bool = true,
      @code : String? = nil,
      @selected_output : String? = nil,
      @extra : Hash(String, JSON::Any) = {} of String => JSON::Any,
    )
    end

    def output(name : String) : Output?
      outputs.find { |o| o.name == name }
    end

    def field(name : String) : Field?
      fields[name]?
    end

    # True when this node is frozen directly or via any upstream node.
    def frozen_effective?(graph : Graph) : Bool
      Crysflow::Engine::Freeze.effective?(self, graph)
    end
  end

  # One end of an edge, as carried structured in `edge.data`.
  struct Handle
    getter id : String
    getter name : String # source: output name; target: field name
    getter types : Array(String)
    getter kind : String # source: dataType (component type); target: field type

    def initialize(@id : String, @name : String, @types : Array(String), @kind : String)
    end
  end

  struct Edge
    getter id : String
    getter source : String
    getter target : String
    getter source_handle : Handle
    getter target_handle : Handle
    getter animated : Bool
    getter class_name : String
    getter selected : Bool

    def initialize(
      @source : String,
      @target : String,
      @source_handle : Handle,
      @target_handle : Handle,
      id : String? = nil,
      @animated : Bool = false,
      @class_name : String = "",
      @selected : Bool = false,
    )
      @id = id || Edge.build_id(source, source_handle, target, target_handle)
    end

    # React-Flow edge id with Langflow-compatible œ-encoded handles.
    def self.build_id(source : String, source_handle : Handle, target : String, target_handle : Handle) : String
      "xy-edge__#{source}#{encode(source_handle.to_source_obj)}-#{target}#{encode(target_handle.to_target_obj)}"
    end

    def self.encode(obj : Hash(String, JSON::Any)) : String
      JSON::Any.new(obj).to_json.gsub('"', "œ")
    end
  end

  # A sticky note on the canvas.
  struct Note
    getter id : String
    getter position : Position
    getter markdown : String
    getter measured_width : Float64?
    getter measured_height : Float64?

    def initialize(
      @id : String,
      @position : Position = Position.zero,
      @markdown : String = "",
      @measured_width : Float64? = nil,
      @measured_height : Float64? = nil,
    )
    end
  end

  # The whole graph (Langflow top-level `data`).
  class Graph
    getter nodes : Array(Node)
    getter edges : Array(Edge)
    getter notes : Array(Note)
    getter viewport : Viewport

    def initialize(
      @nodes : Array(Node) = [] of Node,
      @edges : Array(Edge) = [] of Edge,
      @notes : Array(Note) = [] of Note,
      @viewport : Viewport = Viewport.new,
    )
    end

    def node(id : String) : Node?
      nodes.find { |n| n.id == id }
    end

    def incoming(node_id : String) : Array(Edge)
      edges.select { |e| e.target == node_id }
    end

    def outgoing(node_id : String) : Array(Edge)
      edges.select { |e| e.source == node_id }
    end
  end
end

# Handle -> JSON object conversions (structured form used in edge.data).
struct Crysflow::Flow::Handle
  def to_source_obj : Hash(String, JSON::Any)
    {
      "dataType"     => JSON::Any.new(kind),
      "id"           => JSON::Any.new(id),
      "name"         => JSON::Any.new(name),
      "output_types" => JSON::Any.new(types.map { |t| JSON::Any.new(t) }),
    }
  end

  def to_target_obj : Hash(String, JSON::Any)
    {
      "fieldName"  => JSON::Any.new(name),
      "id"         => JSON::Any.new(id),
      "inputTypes" => JSON::Any.new(types.map { |t| JSON::Any.new(t) }),
      "type"       => JSON::Any.new(kind),
    }
  end
end
