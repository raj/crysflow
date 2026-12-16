require "json"

module Crysflow::Components
  # One parameter (template field) of a component definition.
  struct Param
    getter name : String
    getter display_name : String
    getter widget : String
    getter type : String
    getter default_value : JSON::Any?
    getter global_variable : String?
    getter required : Bool
    getter show : Bool
    getter advanced : Bool
    getter list : Bool
    getter options : Array(String)?
    getter input_types : Array(String)?
    getter info : String
    getter password : Bool
    getter tool_mode : Bool
    getter multiline : Bool

    def initialize(
      @name : String,
      @widget : String = "StrInput",
      @type : String = "str",
      display_name : String? = nil,
      @default_value : JSON::Any? = nil,
      @global_variable : String? = nil,
      @required : Bool = false,
      @show : Bool = true,
      @advanced : Bool = false,
      @list : Bool = false,
      @options : Array(String)? = nil,
      @input_types : Array(String)? = nil,
      @info : String = "",
      @password : Bool = false,
      @tool_mode : Bool = false,
      @multiline : Bool = false,
    )
      @display_name = display_name || name
    end

    def handle? : Bool
      widget == "HandleInput"
    end

    def to_flow_json : Hash(String, JSON::Any)
      obj = {
        "_input_type"  => JSON::Any.new(widget),
        "advanced"     => JSON::Any.new(advanced),
        "display_name" => JSON::Any.new(display_name),
        "dynamic"      => JSON::Any.new(false),
        "info"         => JSON::Any.new(info),
        "multiline"    => JSON::Any.new(multiline),
        "list"         => JSON::Any.new(list),
        "name"         => JSON::Any.new(name),
        "password"     => JSON::Any.new(password),
        "placeholder"  => JSON::Any.new(""),
        "required"     => JSON::Any.new(required),
        "show"         => JSON::Any.new(show),
        "title_case"   => JSON::Any.new(false),
        "tool_mode"    => JSON::Any.new(tool_mode),
        "type"         => JSON::Any.new(type),
      }
      if value = default_value
        obj["value"] = value
      end
      obj["global_variable"] = JSON::Any.new(global_variable) if global_variable
      opts = options
      obj["options"] = JSON::Any.new(opts.map { |o| JSON::Any.new(o) }) if opts
      its = input_types
      obj["input_types"] = JSON::Any.new(its.map { |t| JSON::Any.new(t) }) if its
      obj
    end
  end

  # One declared output (port) of a component.
  struct OutputDef
    getter name : String
    getter display_name : String
    getter method : String
    getter types : Array(String)
    getter selected : String?
    getter group_outputs : Bool
    getter tool_mode : Bool

    def initialize(
      @name : String,
      @method : String,
      @types : Array(String),
      display_name : String? = nil,
      @selected : String? = nil,
      @group_outputs : Bool = false,
      @tool_mode : Bool = false,
    )
      @display_name = display_name || name
    end

    def to_flow_json : Hash(String, JSON::Any)
      {
        "allows_loop"   => JSON::Any.new(false),
        "cache"         => JSON::Any.new(true),
        "display_name"  => JSON::Any.new(display_name),
        "group_outputs" => JSON::Any.new(group_outputs),
        "method"        => JSON::Any.new(method),
        "name"          => JSON::Any.new(name),
        "selected"      => selected ? JSON::Any.new(selected) : JSON::Any.new(types.size == 1 ? types[0] : nil),
        "tool_mode"     => JSON::Any.new(tool_mode),
        "types"         => JSON::Any.new(types.map { |t| JSON::Any.new(t) }),
        "value"         => JSON::Any.new("__UNDEFINED__"),
      }
    end
  end

  # Static definition of a component type, emitted by the macro DSL.
  struct Definition
    getter name : String
    getter display_name : String
    getter description : String
    getter icon : String
    getter documentation : String
    getter category : String
    getter bundle : String
    getter base_classes : Array(String)
    getter params : Array(Param)
    getter outputs : Array(OutputDef)
    getter runtime : String
    getter version : String
    getter module_path : String
    getter frozen : Bool
    getter legacy : Bool
    getter beta : Bool

    def initialize(
      @name : String,
      display_name : String? = nil,
      @description : String = "",
      @icon : String = "",
      @documentation : String = "",
      @category : String = "Core",
      @bundle : String = "",
      @base_classes : Array(String) = [] of String,
      @params : Array(Param) = [] of Param,
      @outputs : Array(OutputDef) = [] of OutputDef,
      @runtime : String = "builtin",
      @version : String = "1.0",
      @module_path : String = "",
      @frozen : Bool = false,
      @legacy : Bool = false,
      @beta : Bool = false,
    )
      @display_name = display_name || name
    end

    # The exact `data.node` snapshot shape of the flow JSON schema.
    def to_flow_json : Hash(String, JSON::Any)
      template = {
        "_type" => JSON::Any.new("Component"),
      } of String => JSON::Any
      params.each do |param|
        template[param.name] = JSON::Any.new(param.to_flow_json)
      end

      {
        "name"              => JSON::Any.new(name),
        "display_name"      => JSON::Any.new(display_name),
        "description"       => JSON::Any.new(description),
        "documentation"     => JSON::Any.new(documentation),
        "icon"              => JSON::Any.new(icon),
        "base_classes"      => JSON::Any.new(base_classes.map { |c| JSON::Any.new(c) }),
        "beta"              => JSON::Any.new(beta),
        "legacy"            => JSON::Any.new(legacy),
        "edited"            => JSON::Any.new(false),
        "frozen"            => JSON::Any.new(frozen),
        "pinned"            => JSON::Any.new(false),
        "minimized"         => JSON::Any.new(false),
        "tool_mode"         => JSON::Any.new(false),
        "field_order"       => JSON::Any.new(params.map { |p| JSON::Any.new(p.name) }),
        "output_types"      => JSON::Any.new([] of JSON::Any),
        "conditional_paths" => JSON::Any.new([] of JSON::Any),
        "custom_fields"     => JSON::Any.new({} of String => JSON::Any),
        "crysflow_version"  => JSON::Any.new(version),
        "metadata"          => JSON::Any.new({
          "code_hash" => JSON::Any.new(""),
          "module"    => JSON::Any.new(module_path),
          "runtime"   => JSON::Any.new(runtime),
        }),
        "template" => JSON::Any.new(template),
        "outputs"  => JSON::Any.new(outputs.map { |o| JSON::Any.new(o.to_flow_json) }),
      }
    end

    def to_json_object : Hash(String, JSON::Any)
      obj = to_flow_json
      obj["category"] = JSON::Any.new(category)
      obj["bundle"] = JSON::Any.new(bundle)
      obj["version"] = JSON::Any.new(version)
      obj["runtime"] = JSON::Any.new(runtime)
      obj["params"] = JSON::Any.new(params.map do |p|
        field = {
          "name"            => JSON::Any.new(p.name),
          "display_name"    => JSON::Any.new(p.display_name),
          "_input_type"     => JSON::Any.new(p.widget),
          "type"            => JSON::Any.new(p.type),
          "required"        => JSON::Any.new(p.required),
          "advanced"        => JSON::Any.new(p.advanced),
          "show"            => JSON::Any.new(p.show),
          "list"            => JSON::Any.new(p.list),
          "input_types"     => p.input_types ? JSON::Any.new(p.input_types.not_nil!.map { |t| JSON::Any.new(t) }) : JSON::Any.new(nil),
          "global_variable" => p.global_variable ? JSON::Any.new(p.global_variable) : JSON::Any.new(nil),
          "info"            => JSON::Any.new(p.info),
          "multiline"       => JSON::Any.new(p.multiline),
          "tool_mode"       => JSON::Any.new(p.tool_mode),
          "password"        => JSON::Any.new(p.password),
        }
        if dv = p.default_value
          field["default_value"] = dv
        end
        if p.options
          field["options"] = JSON::Any.new(p.options.not_nil!.map { |o| JSON::Any.new(o) })
        end
        JSON::Any.new(field)
      end)
      obj
    end
  end
end
