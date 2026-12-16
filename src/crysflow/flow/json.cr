require "json"

module Crysflow::Flow
  # A flow document: metadata plus the graph (IMPLEMENTATION_1_2.md §2.1).
  # Parsing never raises on unknown keys — they are preserved in `extra`
  # and written back verbatim. Structural problems raise `ValidationError`.
  class Flow
    property id : String?
    getter name : String
    getter description : String
    getter tags : Array(String)
    getter icon : String?
    getter icon_bg_color : String?
    getter endpoint_name : String?
    property folder_id : String?
    getter is_component : Bool
    getter locked : Bool
    getter mcp_enabled : Bool
    getter webhook : Bool
    getter a2a_enabled : Bool
    getter flow_type : String
    getter crysflow_version : String
    getter graph : Graph
    getter extra : Hash(String, JSON::Any)

    def initialize(
      @name : String,
      @description : String = "",
      @id : String? = nil,
      @tags : Array(String) = [] of String,
      @icon : String? = nil,
      @icon_bg_color : String? = nil,
      @endpoint_name : String? = nil,
      @folder_id : String? = nil,
      @is_component : Bool = false,
      @locked : Bool = false,
      @mcp_enabled : Bool = false,
      @webhook : Bool = false,
      @a2a_enabled : Bool = false,
      @flow_type : String = "workflow",
      @crysflow_version : String = "1.0",
      @graph : Graph = Graph.new,
      @extra : Hash(String, JSON::Any) = {} of String => JSON::Any,
    )
    end

    def self.from_json(raw : String | JSON::Any) : Flow
      root = raw.is_a?(String) ? JSON.parse(raw) : raw
      obj = root.as_h? || raise Crysflow::ValidationError.new("flow document must be a JSON object")

      name = obj["name"]?.try(&.as_s?)
      raise Crysflow::ValidationError.new("flow name is required") unless name

      data = obj["data"]?.try(&.as_h?)
      raise Crysflow::ValidationError.new("flow data (nodes/edges/viewport) is required") unless data

      new(
        name: name,
        description: str(obj, "description"),
        id: obj["id"]?.try(&.as_s?),
        tags: str_array(obj, "tags"),
        icon: obj["icon"]?.try(&.as_s?),
        icon_bg_color: obj["icon_bg_color"]?.try(&.as_s?),
        endpoint_name: obj["endpoint_name"]?.try(&.as_s?),
        folder_id: obj["folder_id"]?.try(&.as_s?),
        is_component: bool_or(obj, "is_component", false),
        locked: bool_or(obj, "locked", false),
        mcp_enabled: bool_or(obj, "mcp_enabled", false),
        webhook: bool_or(obj, "webhook", false),
        a2a_enabled: bool_or(obj, "a2a_enabled", false),
        flow_type: str(obj, "flow_type", "workflow"),
        crysflow_version: str(obj, "crysflow_version", "1.0"),
        graph: parse_graph(data),
        extra: unknown_keys(obj, FLOW_KNOWN_KEYS),
      )
    rescue ex : JSON::ParseException
      raise Crysflow::ValidationError.new("invalid JSON: #{ex.message}")
    end

    def to_json_object : Hash(String, JSON::Any)
      obj = extra.dup
      obj["name"] = JSON::Any.new(name)
      obj["description"] = JSON::Any.new(description)
      obj["id"] = Flow.json_or_null(id)
      obj["tags"] = JSON::Any.new(tags.map { |t| JSON::Any.new(t) })
      obj["icon"] = Flow.json_or_null(icon)
      obj["icon_bg_color"] = Flow.json_or_null(icon_bg_color)
      obj["endpoint_name"] = Flow.json_or_null(endpoint_name)
      obj["folder_id"] = Flow.json_or_null(folder_id)
      obj["is_component"] = JSON::Any.new(is_component)
      obj["locked"] = JSON::Any.new(locked)
      obj["mcp_enabled"] = JSON::Any.new(mcp_enabled)
      obj["webhook"] = JSON::Any.new(webhook)
      obj["a2a_enabled"] = JSON::Any.new(a2a_enabled)
      obj["flow_type"] = JSON::Any.new(flow_type)
      obj["crysflow_version"] = JSON::Any.new(crysflow_version)
      obj["data"] = JSON::Any.new(graph.to_json_object)
      obj
    end

    def to_json(io : IO) : Nil
      to_json_object.to_json(io)
    end

    # --- graph parsing ---------------------------------------------------

    private def self.parse_graph(data : Hash(String, JSON::Any)) : Graph
      nodes = [] of Node
      notes = [] of Note
      seen_ids = Set(String).new
      (data["nodes"]?.try(&.as_a?) || [] of JSON::Any).each do |raw|
        case parsed = parse_node(raw)
        when Node
          if seen_ids.includes?(parsed.id)
            raise Crysflow::ValidationError.new("duplicate node id #{parsed.id.inspect}")
          end
          seen_ids.add(parsed.id)
          nodes << parsed
        when Note
          notes << parsed
        end
      end

      edges = (data["edges"]?.try(&.as_a?) || [] of JSON::Any).map { |raw| parse_edge(raw) }

      viewport = case vp = data["viewport"]?.try(&.as_h?)
                 when Hash
                   Viewport.new(num(vp, "x"), num(vp, "y"), vp["zoom"]?.try(&.as_f?) || 1.0)
                 else
                   Viewport.new
                 end

      Graph.new(nodes: nodes, edges: edges, notes: notes, viewport: viewport)
    end

    private def self.parse_node(raw : JSON::Any) : Node | Note
      obj = raw.as_h? || raise Crysflow::ValidationError.new("node must be an object")
      case type = obj["type"]?.try(&.as_s?) || ""
      when "genericNode" then parse_component_node(obj)
      when "noteNode"    then parse_note(obj)
      else
        raise Crysflow::ValidationError.new("unsupported node type: #{type.inspect}")
      end
    end

    private def self.parse_component_node(obj : Hash(String, JSON::Any)) : Node
      data = obj["data"]?.try(&.as_h?) || ({} of String => JSON::Any)
      definition = data["node"]?.try(&.as_h?) || ({} of String => JSON::Any)

      id = str(obj, "id", str(data, "id"))
      raise Crysflow::ValidationError.new("genericNode is missing its id") if id.empty?
      type = str(data, "type")
      display_name = str(definition, "display_name", type)

      template = definition["template"]?.try(&.as_h?) || ({} of String => JSON::Any)
      fields = {} of String => Field
      code : String? = nil
      template.each do |key, value|
        next if key == "_type"

        if key == "code"
          code = value["value"]?.try(&.as_s?)
          next
        end
        field = parse_field(key, value)
        if fields.has_key?(field.name)
          raise Crysflow::ValidationError.new(
            "duplicate field #{field.name.inspect} in node #{id.inspect}")
        end
        fields[field.name] = field
      end

      metadata_obj = definition["metadata"]?.try(&.as_h?) || ({} of String => JSON::Any)
      metadata = ComponentMetadata.new(
        module: str(metadata_obj, "module"),
        code_hash: str(metadata_obj, "code_hash"),
        runtime: str(metadata_obj, "runtime", "builtin"),
      )

      outputs = (definition["outputs"]?.try(&.as_a?) || [] of JSON::Any).map { |o| parse_output(o) }

      position = parse_position(obj["position"]?)
      measured = obj["measured"]?.try(&.as_h?)

      Node.new(
        id: id,
        type: type,
        display_name: display_name,
        description: str(definition, "description"),
        documentation: str(definition, "documentation"),
        icon: str(definition, "icon"),
        base_classes: str_array(definition, "base_classes"),
        position: position,
        measured_width: measured.try { |m| m["width"]?.try(&.as_f?) },
        measured_height: measured.try { |m| m["height"]?.try(&.as_f?) },
        fields: fields,
        field_order: parse_field_order(definition, template, fields),
        outputs: outputs,
        metadata: metadata,
        frozen: bool_or(definition, "frozen", false),
        tool_mode: bool_or(definition, "tool_mode", false),
        edited: bool_or(definition, "edited", false),
        minimized: bool_or(definition, "minimized", false),
        show_node: bool_or(data, "showNode", true),
        code: code,
        selected_output: data["selected_output"]?.try(&.as_s?) || data["selected_output_type"]?.try(&.as_s?),
        extra: unknown_keys(definition, DEFINITION_KNOWN_KEYS),
      )
    end

    private def self.parse_note(obj : Hash(String, JSON::Any)) : Note
      data = obj["data"]?.try(&.as_h?) || ({} of String => JSON::Any)
      definition = data["node"]?.try(&.as_h?) || ({} of String => JSON::Any)
      measured = obj["measured"]?.try(&.as_h?)

      Note.new(
        id: str(obj, "id", str(data, "id")),
        position: parse_position(obj["position"]?),
        markdown: str(definition, "description"),
        measured_width: measured.try { |m| m["width"]?.try(&.as_f?) },
        measured_height: measured.try { |m| m["height"]?.try(&.as_f?) },
      )
    end

    private def self.parse_field(key : String, raw : JSON::Any) : Field
      obj = raw.as_h? || ({} of String => JSON::Any)
      Field.new(
        name: str(obj, "name", key),
        display_name: obj["display_name"]?.try(&.as_s?),
        widget: obj["_input_type"]?.try(&.as_s?),
        type: str(obj, "type", "str"),
        input_types: obj["input_types"]?.try { |v| v.as_a?.try(&.map { |e| e.as_s? }.compact) },
        value: obj["value"]?,
        global_variable: obj["global_variable"]?.try(&.as_s?),
        required: bool_or(obj, "required", false),
        show: bool_or(obj, "show", true),
        advanced: bool_or(obj, "advanced", false),
        list: bool_or(obj, "list", false),
        options: obj["options"]?.try(&.as_a?),
        tool_mode: bool_or(obj, "tool_mode", false),
        extra: unknown_keys(obj, FIELD_KNOWN_KEYS),
      )
    end

    private def self.parse_output(raw : JSON::Any) : Output
      obj = raw.as_h? || ({} of String => JSON::Any)
      Output.new(
        name: str(obj, "name"),
        display_name: obj["display_name"]?.try(&.as_s?),
        method: str(obj, "method"),
        types: str_array(obj, "types"),
        selected: obj["selected"]?.try(&.as_s?),
        group_outputs: bool_or(obj, "group_outputs", false),
        tool_mode: bool_or(obj, "tool_mode", false),
        extra: unknown_keys(obj, OUTPUT_KNOWN_KEYS),
      )
    end

    private def self.parse_edge(raw : JSON::Any) : Edge
      obj = raw.as_h? || raise Crysflow::ValidationError.new("edge must be an object")
      source = str(obj, "source")
      target = str(obj, "target")
      raise Crysflow::ValidationError.new("edge source/target are required") if source.empty? || target.empty?

      data = obj["data"]?.try(&.as_h?)
      source_obj = (data.try { |d| d["sourceHandle"]?.try(&.as_h?) }) ||
                   decode_handle_string(obj["sourceHandle"]?.try(&.as_s?) || "")
      target_obj = (data.try { |d| d["targetHandle"]?.try(&.as_h?) }) ||
                   decode_handle_string(obj["targetHandle"]?.try(&.as_s?) || "")

      source_handle = Handle.new(
        id: str(source_obj, "id", source),
        name: str(source_obj, "name"),
        types: str_array(source_obj, "output_types"),
        kind: str(source_obj, "dataType"),
      )
      target_types = str_array(target_obj, "inputTypes")
      target_types = str_array(target_obj, "output_types") if target_types.empty?
      target_handle = Handle.new(
        id: str(target_obj, "id", target),
        name: str(target_obj, "fieldName"),
        types: target_types,
        kind: str(target_obj, "type", "other"),
      )

      Edge.new(
        source: source,
        target: target,
        source_handle: source_handle,
        target_handle: target_handle,
        id: obj["id"]?.try(&.as_s?),
        animated: bool_or(obj, "animated", false),
        class_name: str(obj, "className"),
        selected: bool_or(obj, "selected", false),
      )
    end

    private def self.decode_handle_string(encoded : String) : Hash(String, JSON::Any)
      return {} of String => JSON::Any if encoded.empty?

      JSON.parse(encoded.gsub("œ", "\"")).as_h? ||
        raise Crysflow::ValidationError.new("edge handle is not a JSON object: #{encoded.inspect}")
    rescue ex : JSON::ParseException
      raise Crysflow::ValidationError.new("cannot decode edge handle #{encoded.inspect}: #{ex.message}")
    end

    private def self.parse_position(raw : JSON::Any?) : Position
      obj = raw.try(&.as_h?)
      return Position.zero unless obj

      Position.new(num(obj, "x"), num(obj, "y"))
    end

    private def self.parse_field_order(
      definition : Hash(String, JSON::Any),
      template : Hash(String, JSON::Any),
      fields : Hash(String, Field),
    ) : Array(String)
      order = str_array(definition, "field_order")
      return order unless order.empty?

      template.keys.reject { |k| k == "_type" || k == "code" }
    end

    # --- serialization ---------------------------------------------------

    def self.json_or_null(value : String?) : JSON::Any
      value ? JSON::Any.new(value) : JSON::Any.new(nil)
    end

    private def self.field_to_obj(field : Field) : Hash(String, JSON::Any)
      obj = field.extra.dup
      obj["_input_type"] = JSON::Any.new(field.widget) if field.widget
      obj["advanced"] = JSON::Any.new(field.advanced)
      obj["display_name"] = JSON::Any.new(field.display_name)
      obj["dynamic"] = JSON::Any.new(false)
      obj["list"] = JSON::Any.new(field.list)
      obj["name"] = JSON::Any.new(field.name)
      obj["options"] = JSON::Any.new(field.options) if field.options
      obj["password"] = JSON::Any.new(field.type == "secret")
      obj["placeholder"] = JSON::Any.new(field.extra["placeholder"]?.try(&.as_s?) || "")
      obj["required"] = JSON::Any.new(field.required)
      obj["show"] = JSON::Any.new(field.show)
      obj["title_case"] = JSON::Any.new(false)
      obj["tool_mode"] = JSON::Any.new(false)
      obj["type"] = JSON::Any.new(field.type)
      if field.global_variable
        obj["global_variable"] = JSON::Any.new(field.global_variable)
        obj.delete("value")
      elsif value = field.value
        obj["value"] = value
      end
      obj["input_types"] = JSON::Any.new(field.input_types.not_nil!.map { |t| JSON::Any.new(t) }) if field.input_types
      obj
    end

    private def self.output_to_obj(output : Output) : Hash(String, JSON::Any)
      obj = output.extra.dup
      obj["allows_loop"] = JSON::Any.new(false)
      obj["cache"] = JSON::Any.new(true)
      obj["display_name"] = JSON::Any.new(output.display_name)
      obj["group_outputs"] = JSON::Any.new(output.group_outputs)
      obj["method"] = JSON::Any.new(output.method)
      obj["name"] = JSON::Any.new(output.name)
      obj["selected"] = output.selected ? JSON::Any.new(output.selected) : json_or_null(output.types.size == 1 ? output.types[0] : nil)
      obj["tool_mode"] = JSON::Any.new(output.tool_mode)
      obj["types"] = JSON::Any.new(output.types.map { |t| JSON::Any.new(t) })
      obj["value"] = JSON::Any.new("__UNDEFINED__") unless obj.has_key?("value")
      obj
    end

    private def self.node_to_obj(node : Node) : Hash(String, JSON::Any)
      definition = node.extra.dup
      definition["base_classes"] = JSON::Any.new(node.base_classes.map { |t| JSON::Any.new(t) })
      definition["beta"] = JSON::Any.new(false)
      definition["conditional_paths"] = JSON::Any.new([] of JSON::Any)
      definition["custom_fields"] = JSON::Any.new({} of String => JSON::Any)
      definition["description"] = JSON::Any.new(node.description)
      definition["display_name"] = JSON::Any.new(node.display_name)
      definition["documentation"] = JSON::Any.new(node.documentation)
      definition["edited"] = JSON::Any.new(node.edited)
      definition["field_order"] = JSON::Any.new(node.field_order.map { |f| JSON::Any.new(f) })
      definition["frozen"] = JSON::Any.new(node.frozen)
      definition["icon"] = JSON::Any.new(node.icon)
      definition["legacy"] = JSON::Any.new(false)
      definition["crysflow_version"] = JSON::Any.new("1.0")
      definition["metadata"] = JSON::Any.new({
        "code_hash" => JSON::Any.new(node.metadata.code_hash),
        "module"    => JSON::Any.new(node.metadata.module),
        "runtime"   => JSON::Any.new(node.metadata.runtime),
      })
      definition["minimized"] = JSON::Any.new(node.minimized)
      definition["output_types"] = JSON::Any.new([] of JSON::Any)
      definition["outputs"] = JSON::Any.new(node.outputs.map { |o| JSON::Any.new(output_to_obj(o)) })
      definition["pinned"] = JSON::Any.new(false)

      template = {"_type" => JSON::Any.new("Component")}
      if code = node.code
        template["code"] = JSON::Any.new({
          "_input_type" => JSON::Any.new("CodeInput"),
          "name"        => JSON::Any.new("code"),
          "type"        => JSON::Any.new("code"),
          "value"       => JSON::Any.new(code),
          "required"    => JSON::Any.new(true),
          "show"        => JSON::Any.new(true),
          "multiline"   => JSON::Any.new(true),
        })
      end
      node.field_order.each do |fname|
        template[fname] = JSON::Any.new(field_to_obj(node.fields[fname])) if node.fields.has_key?(fname)
      end
      node.fields.each do |fname, field|
        template[fname] = JSON::Any.new(field_to_obj(field)) unless template.has_key?(fname)
      end
      definition["template"] = JSON::Any.new(template)
      definition["tool_mode"] = JSON::Any.new(node.tool_mode)

      data = {
        "id"       => JSON::Any.new(node.id),
        "type"     => JSON::Any.new(node.type),
        "showNode" => JSON::Any.new(node.show_node),
        "node"     => JSON::Any.new(definition),
      }
      if sel = node.selected_output
        data["selected_output"] = JSON::Any.new(sel)
        data["selected_output_type"] = JSON::Any.new(sel)
      end

      obj = {
        "id"       => JSON::Any.new(node.id),
        "type"     => JSON::Any.new("genericNode"),
        "position" => JSON::Any.new({"x" => JSON::Any.new(node.position.x), "y" => JSON::Any.new(node.position.y)}),
        "data"     => JSON::Any.new(data),
      }
      if (w = node.measured_width) && (h = node.measured_height)
        obj["measured"] = JSON::Any.new({"width" => JSON::Any.new(w), "height" => JSON::Any.new(h)})
      end
      obj
    end

    private def self.note_to_obj(note : Note) : Hash(String, JSON::Any)
      obj = {
        "id"       => JSON::Any.new(note.id),
        "type"     => JSON::Any.new("noteNode"),
        "position" => JSON::Any.new({"x" => JSON::Any.new(note.position.x), "y" => JSON::Any.new(note.position.y)}),
        "data"     => JSON::Any.new({
          "id"   => JSON::Any.new(note.id),
          "type" => JSON::Any.new("Note"),
          "node" => JSON::Any.new({
            "description" => JSON::Any.new(note.markdown),
            "template"    => JSON::Any.new({} of String => JSON::Any),
          }),
        }),
      }
      if (w = note.measured_width) && (h = note.measured_height)
        obj["measured"] = JSON::Any.new({"width" => JSON::Any.new(w), "height" => JSON::Any.new(h)})
      end
      obj
    end

    private def self.edge_to_obj(edge : Edge) : Hash(String, JSON::Any)
      {
        "animated"  => JSON::Any.new(edge.animated),
        "className" => JSON::Any.new(edge.class_name),
        "data"      => JSON::Any.new({
          "sourceHandle" => JSON::Any.new(edge.source_handle.to_source_obj),
          "targetHandle" => JSON::Any.new(edge.target_handle.to_target_obj),
        }),
        "id"           => JSON::Any.new(edge.id),
        "selected"     => JSON::Any.new(edge.selected),
        "source"       => JSON::Any.new(edge.source),
        "sourceHandle" => JSON::Any.new(Edge.encode(edge.source_handle.to_source_obj)),
        "target"       => JSON::Any.new(edge.target),
        "targetHandle" => JSON::Any.new(Edge.encode(edge.target_handle.to_target_obj)),
      }
    end

    # --- small accessors ---------------------------------------------------

    FLOW_KNOWN_KEYS = %w[name description id tags icon icon_bg_color endpoint_name folder_id
      is_component locked mcp_enabled webhook a2a_enabled flow_type
      crysflow_version data]
    DEFINITION_KNOWN_KEYS = %w[name display_name description documentation icon base_classes
      beta legacy edited frozen minimized pinned tool_mode
      field_order output_types conditional_paths custom_fields
      crysflow_version metadata template outputs]
    FIELD_KNOWN_KEYS = %w[name display_name _input_type type value global_variable required
      show advanced list options input_types]
    OUTPUT_KNOWN_KEYS = %w[name display_name method types selected group_outputs tool_mode
      allows_loop cache value]

    private def self.str(obj : Hash(String, JSON::Any), key : String, default : String = "") : String
      obj[key]?.try(&.as_s?) || default
    end

    private def self.bool_or(obj : Hash(String, JSON::Any), key : String, default : Bool) : Bool
      obj[key]?.try(&.as_bool?) || default
    end

    private def self.num(obj : Hash(String, JSON::Any), key : String) : Float64
      obj[key]?.try(&.as_f?) || 0.0
    end

    private def self.str_array(obj : Hash(String, JSON::Any), key : String) : Array(String)
      obj[key]?.try { |v| v.as_a?.try(&.map { |e| e.as_s? }.compact) } || [] of String
    end

    private def self.unknown_keys(obj : Hash(String, JSON::Any), known : Array(String)) : Hash(String, JSON::Any)
      extra = {} of String => JSON::Any
      obj.each do |k, v|
        extra[k] = v unless known.includes?(k)
      end
      extra
    end
  end

  class Graph
    def to_json_object : Hash(String, JSON::Any)
      nodes_json = nodes.map { |n| JSON::Any.new(Flow.node_to_obj_pub(n)) }
      notes.each { |note| nodes_json << JSON::Any.new(Flow.note_to_obj_pub(note)) }
      {
        "nodes"    => JSON::Any.new(nodes_json),
        "edges"    => JSON::Any.new(edges.map { |e| JSON::Any.new(Flow.edge_to_obj_pub(e)) }),
        "viewport" => JSON::Any.new({
          "x"    => JSON::Any.new(viewport.x),
          "y"    => JSON::Any.new(viewport.y),
          "zoom" => JSON::Any.new(viewport.zoom),
        }),
      }
    end
  end

  class Flow
    # Bridges for Graph#to_json_object (private helpers above stay private to parsing).
    def self.node_to_obj_pub(node : Node) : Hash(String, JSON::Any)
      node_to_obj(node)
    end

    def self.note_to_obj_pub(note : Note) : Hash(String, JSON::Any)
      note_to_obj(note)
    end

    def self.edge_to_obj_pub(edge : Edge) : Hash(String, JSON::Any)
      edge_to_obj(edge)
    end
  end
end
