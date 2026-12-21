require "json"
require "uuid"

module Crysflow
  # Embedded assistant (§12): drafts flows/components from natural language.
  #
  # LLM-backed path (dogfooding): the user's request plus a compact catalog
  # of registered components is sent to the chat model configured via the
  # OPENROUTER_API_KEY global variable; the model answers with a strict
  # mini-spec JSON (nodes = component types + field values, edges = port
  # wiring) that we assemble into a full flow document server-side —
  # injecting component definitions, dynamic variable ports and canonical
  # handles — then validate with the regular graph validator.
  #
  # If the LLM is not configured or its draft fails validation, we fall back
  # to a deterministic keyword heuristic (still schema-validated) so the
  # panel always works. Server contract:
  #
  #   POST /api/v1/assistant/draft  {prompt}
  #     -> {patch: <flow JSON>, issues: [...], source?: <component source>, mode: "llm"|"heuristic"|"component"}
  module Assistant
    Log = ::Log.for("crysflow.assistant")

    def self.draft(prompt : String) : JSON::Any
      downcase = prompt.downcase
      if downcase.includes?("component") || downcase.includes?("custom")
        return component_draft(prompt)
      end

      begin
        return llm_draft(prompt)
      rescue ex : Crysflow::Error | LangChain::Errors::Error | JSON::ParseException | Socket::Error | IO::Error
        Log.warn(exception: ex) { "LLM draft failed, falling back to heuristics" }
      end

      heuristic_draft(prompt)
    end

    # --- LLM-backed draft ---------------------------------------------------

    private def self.assistant_model : LangChain::Providers::OpenAICompatibleChatModel
      api_key = GlobalVariables.resolve(Server.database, "OPENROUTER_API_KEY")
      raise Crysflow::Error.new(503, "assistant: OPENROUTER_API_KEY global variable is not configured") unless api_key
      model_id = ENV["CRYSFLOW_ASSISTANT_MODEL"]? || "nvidia/nemotron-3.5-super-vl:free"
      LangChain::Providers::OpenAICompatibleChatModel.new(
        model_id,
        api_key: api_key,
        base_url: "https://openrouter.ai/api/v1",
        temperature: 0.2,
        max_tokens: 4000,
        timeout: 90.seconds,
      )
    end

    # Compact, deterministic catalog: what the model may use and how ports
    # wire. One line per field keeps the prompt small but expressive.
    private def self.catalog : String
      Components::Registry.all.reject(&.legacy).join("\n") do |d|
        values = d.params.reject { |p| p.widget == "HandleInput" }.map do |p|
          default = p.default_value ? " default=#{p.default_value.to_s[0, 40]}" : ""
          "    value #{p.name}:#{p.type}#{p.required ? " REQUIRED" : ""}#{default}"
        end
        ports_in = d.params.select { |p| p.widget == "HandleInput" }.map do |p|
          "    port in #{p.name} <- #{(p.input_types || [p.type]).join("/")}"
        end
        ports_out = d.outputs.map do |o|
          "    port out #{o.name} -> #{o.types.join("/")}"
        end
        lines = ["- #{d.name} (#{d.display_name}) [#{d.category}]"]
        lines += values + ports_in + ports_out
        lines.join("\n")
      end
    end

    private def self.draft_spec_prompt : String
      <<-PROMPT
        You draft CrysFlow pipelines (Langflow-like) from a user request.

        Answer with ONLY one JSON object, no markdown fence, matching:
        {"name": "...", "description": "...",
         "nodes": [{"type": "<component name from the catalog>", "id": "<short id>", "values": {<field>: <value>...}}],
         "edges": [{"source": "<node id>", "source_output": "<output name>", "target": "<node id>", "target_field": "<field or variable name>"}]}

        Rules:
        - Use ONLY component names from the catalog below.
        - Set "values" only for fields listed as `value` in the catalog; never invent fields.
          Put concrete data from the request into values (URLs, paths, prompts, model names).
        - Wire every REQUIRED port with an edge; keep types compatible across an edge
          (left side of `<-`/`->` symbols).
        - PromptTemplate renders {variable} placeholders: each variable name is a port you may
          wire with target_field set to the variable name.
        - Start with an input component (ChatInput/TextInput/URLLoader/FileLoader/CSVLoader...)
          and end with ChatOutput or TextOutput.
        - 3 to 8 nodes; no tools unless the request needs tool calling.
        - Flow name and description in the user's language.
      PROMPT
    end

    private def self.llm_draft(prompt : String) : JSON::Any
      model = assistant_model
      messages = [
        LangChain::Core::SystemMessage.new(draft_spec_prompt),
        LangChain::Core::HumanMessage.new("Request: #{prompt}\n\nComponent catalog:\n#{catalog}"),
      ] of LangChain::Core::Message
      answer = model.invoke(messages).content
      spec = parse_draft_answer(answer)
      if spec.nil?
        # Reasoning models sometimes burn their token budget thinking and
        # never emit the JSON: show them their answer and demand it again.
        Log.warn { "assistant: unparsable draft answer (first 400 chars): #{answer[0, 400]}" }
        messages << LangChain::Core::AIMessage.new(answer)
        messages << LangChain::Core::HumanMessage.new(
          "Your previous answer was not a single valid JSON object. Answer again with ONLY the JSON object.")
        answer = model.invoke(messages).content
        spec = parse_draft_answer(answer) ||
               raise Crysflow::Error.new(422, "assistant draft: model did not return a JSON object")
      end
      flow_json = assemble_draft(spec)
      flow = Flow::Flow.from_json(flow_json)
      issues = Flow::Validator.validate(flow,
        known_components: Components::Registry.definitions.keys.to_set,
        known_variables: GlobalVariables.snapshot_for(
          Server.database, GlobalVariables.required_names(flow)).keys.to_set)
      if issues.any?(&.error?)
        raise Crysflow::Error.new(422, "assistant draft failed validation: #{issues.select(&.error?).map(&.code).join(", ")}")
      end
      JSON::Any.new({
        "patch"  => JSON::Any.new(flow.to_json_object),
        "issues" => JSON::Any.new(issues.map { |i| JSON::Any.new(i.to_json_object) }),
        "source" => JSON::Any.new(nil),
        "mode"   => JSON::Any.new("llm"),
      })
    end

    # Parse the model answer into a JSON spec: sanitizer first, then the
    # first balanced `{...}` block (string-aware depth counting) for answers
    # drowned in prose. Returns nil when nothing parseable remains.
    private def self.parse_draft_answer(answer : String) : JSON::Any?
      begin
        JSON.parse(LangChain::Core::JsonSanitizer.extract(answer))
      rescue JSON::ParseException
        candidate = first_json_object(answer) || return nil
        begin
          JSON.parse(candidate)
        rescue JSON::ParseException
          nil
        end
      end
    end

    # First balanced `{...}` block of *text*, string-escape aware. Returns
    # nil when the block never closes (e.g. an answer truncated mid-JSON).
    private def self.first_json_object(text : String) : String?
      started = false
      depth = 0
      in_string = false
      escape = false
      buffer = IO::Memory.new
      text.each_char do |ch|
        unless started
          if ch == '{'
            started = true
            depth = 1
            buffer << ch
          end
          next
        end
        buffer << ch
        if escape
          escape = false
        elsif in_string
          if ch == '\\'
            escape = true
          elsif ch == '"'
            in_string = false
          end
        elsif ch == '"'
          in_string = true
        elsif ch == '{'
          depth += 1
        elsif ch == '}'
          depth -= 1
          return buffer.to_s if depth == 0
        end
      end
      nil
    end

    # Turns the model's mini-spec into a full flow document: injects the real
    # component definitions (field widgets, defaults, outputs), adds dynamic
    # variable ports when an edge targets an unknown field, and builds
    # canonical edge handles.
    private def self.assemble_draft(spec : JSON::Any) : String
      spec_nodes = spec["nodes"]?.try(&.as_a?) ||
                   raise Crysflow::Error.new(422, "assistant draft has no nodes array")
      spec_edges = spec["edges"]?.try(&.as_a?) || [] of JSON::Any

      nodes = [] of JSON::Any
      node_types = {} of String => String
      templates = {} of String => Hash(String, JSON::Any)
      seen_ids = Set(String).new
      spec_nodes.each_with_index do |n, index|
        type = n["type"]?.try(&.as_s?) || ""
        definition = Components::Registry.get(type) ||
                     raise Crysflow::Error.new(422, "assistant draft used unknown component #{type.inspect}")
        node_json = definition.to_flow_json
        template = node_json["template"].as_h

        id = n["id"]?.try(&.as_s?).try { |s| s.gsub(/[^A-Za-z0-9_-]/, "").presence }
        id = nil if id && seen_ids.includes?(id) # collision -> regenerate
        id ||= "#{type}-#{index + 1}"
        seen_ids.add(id)
        node_types[id] = type
        templates[id] = template

        if values = n["values"]?.try(&.as_h?)
          values.each do |field_name, value|
            field = template[field_name]?.try(&.as_h?)
            next unless field
            next if field["_input_type"]?.try(&.as_s?) == "HandleInput"
            field["value"] = value
          end
        end

        nodes << JSON::Any.new({
          "data"     => JSON::Any.new({
            "id"       => JSON::Any.new(id),
            "type"     => JSON::Any.new(type),
            "showNode" => JSON::Any.new(true),
            "node"     => JSON::Any.new(node_json),
          }),
          "id"         => JSON::Any.new(id),
          "measured"   => JSON::Any.new({"height" => JSON::Any.new(200), "width" => JSON::Any.new(320)}),
          "position"   => JSON::Any.new({
            "x" => JSON::Any.new((index % 3) * 360.0),
            "y" => JSON::Any.new((index // 3) * 240.0),
          }),
          "selected"   => JSON::Any.new(false),
          "type"       => JSON::Any.new("genericNode"),
        })
      end

      edges = [] of JSON::Any
      spec_edges.each do |e|
        source_id = e["source"]?.try(&.as_s?) || ""
        target_id = e["target"]?.try(&.as_s?) || ""
        next unless seen_ids.includes?(source_id) && seen_ids.includes?(target_id)

        source_type = node_types[source_id]
        source_def = Components::Registry.get(source_type).not_nil!
        output_name = e["source_output"]?.try(&.as_s?) || ""
        output_def = source_def.outputs.find { |o| o.name == output_name } || source_def.outputs.first?
        next unless output_def

        target_type = node_types[target_id]
        target_def = Components::Registry.get(target_type).not_nil!
        field_name = e["target_field"]?.try(&.as_s?) || ""
        next if field_name.empty?

        # Dynamic port (e.g. a PromptTemplate {variable}): add the handle
        # field the way the canvas does when the user draws the edge.
        target_template = templates[target_id]
        unless target_template[field_name]?
          target_template[field_name] = JSON::Any.new({
            "_input_type"  => JSON::Any.new("HandleInput"),
            "advanced"     => JSON::Any.new(false),
            "display_name" => JSON::Any.new(field_name),
            "dynamic"      => JSON::Any.new(false),
            "info"         => JSON::Any.new("Prompt variable"),
            "list"         => JSON::Any.new(false),
            "name"         => JSON::Any.new(field_name),
            "password"     => JSON::Any.new(false),
            "placeholder"  => JSON::Any.new(""),
            "required"     => JSON::Any.new(false),
            "show"         => JSON::Any.new(true),
            "title_case"   => JSON::Any.new(false),
            "tool_mode"    => JSON::Any.new(false),
            "type"         => JSON::Any.new("other"),
            "input_types"  => JSON::Any.new(["Message"].map { |t| JSON::Any.new(t) }),
          })
        end

        source_handle = {
          "dataType"     => JSON::Any.new(source_type),
          "id"           => JSON::Any.new(source_id),
          "name"         => JSON::Any.new(output_def.name),
          "output_types" => JSON::Any.new(output_def.types.map { |t| JSON::Any.new(t) }),
        }
        field_json = target_template[field_name].as_h
        accepted = field_json["input_types"]?.try(&.as_a?).try(&.map { |t| t.as_s? || "Message" })
        accepted = accepted.nil? || accepted.empty? ? [field_json["type"]?.try(&.as_s?) || "Message"] : accepted
        target_handle = {
          "fieldName"  => JSON::Any.new(field_name),
          "id"         => JSON::Any.new(target_id),
          "inputTypes" => JSON::Any.new(accepted.map { |t| JSON::Any.new(t) }),
          "type"       => JSON::Any.new("other"),
        }
        encoded_source = JSON::Any.new(source_handle).to_json.gsub('"', "œ")
        encoded_target = JSON::Any.new(target_handle).to_json.gsub('"', "œ")
        edges << JSON::Any.new({
          "animated"     => JSON::Any.new(false),
          "className"    => JSON::Any.new(""),
          "data"         => JSON::Any.new({"sourceHandle" => JSON::Any.new(source_handle),
                                           "targetHandle" => JSON::Any.new(target_handle)}),
          "id"           => JSON::Any.new("xy-edge__#{source_id}#{encoded_source}-#{target_id}#{encoded_target}"),
          "selected"     => JSON::Any.new(false),
          "source"       => JSON::Any.new(source_id),
          "sourceHandle" => JSON::Any.new(encoded_source),
          "target"       => JSON::Any.new(target_id),
          "targetHandle" => JSON::Any.new(encoded_target),
        })
      end

      name = spec["name"]?.try(&.as_s?).try(&.strip.presence) || "Assistant Draft"
      description = spec["description"]?.try(&.as_s?) || ""
      document = {
        "name"             => JSON::Any.new(name),
        "description"      => JSON::Any.new(description),
        "id"               => JSON::Any.new(UUID.random.to_s),
        "tags"             => JSON::Any.new(["assistant-draft"].map { |t| JSON::Any.new(t) }),
        "is_component"     => JSON::Any.new(false),
        "locked"           => JSON::Any.new(false),
        "mcp_enabled"      => JSON::Any.new(false),
        "webhook"          => JSON::Any.new(false),
        "a2a_enabled"      => JSON::Any.new(false),
        "flow_type"        => JSON::Any.new("workflow"),
        "crysflow_version" => JSON::Any.new("1.0"),
        "data"             => JSON::Any.new({
          "nodes"    => JSON::Any.new(nodes),
          "edges"    => JSON::Any.new(edges),
          "viewport" => JSON::Any.new({
            "x"    => JSON::Any.new(0.0),
            "y"    => JSON::Any.new(0.0),
            "zoom" => JSON::Any.new(0.85),
          }),
        }),
      } of String => JSON::Any
      JSON::Any.new(document).to_json
    end

    # --- heuristic fallback + component source ------------------------------

    private def self.heuristic_draft(prompt : String) : JSON::Any
      downcase = prompt.downcase
      template_name = if downcase.includes?("rag") || downcase.includes?("retriev") || downcase.includes?("vector")
                        "Basic RAG"
                      elsif downcase.includes?("webhook")
                        "Webhook Agent"
                      elsif downcase.includes?("sql")
                        "SQL Agent"
                      elsif downcase.includes?("mcp")
                        "MCP Client Agent"
                      else
                        "Simple Agent (OpenRouter)"
                      end
      patch_flow(template_name, prompt)
    end

    private def self.patch_flow(template_name : String, _prompt : String) : JSON::Any
      template = Templates::STARTERS.find { |t| t[:name] == template_name } ||
                 raise Crysflow::Error.new(500, "assistant template #{template_name.inspect} missing")
      flow = Flow::Flow.from_json(template[:json])
      issues = Flow::Validator.validate(flow,
        known_components: Components::Registry.definitions.keys.to_set)
      JSON::Any.new({
        "patch"  => JSON::Any.new(flow.to_json_object),
        "issues" => JSON::Any.new(issues.map { |i| JSON::Any.new(i.to_json_object) }),
        "source" => JSON::Any.new(nil),
        "mode"   => JSON::Any.new("heuristic"),
      })
    end

    private def self.component_draft(prompt : String) : JSON::Any
      name = prompt.gsub(/[^A-Za-z0-9]+/, " ").split(" ").reject { |w| w.empty? }.first? || "Custom"
      class_name = name.capitalize + "Component"
      source = <<-CRYSTAL
        require "json"

        # Generated by the CrysFlow assistant from: #{prompt[0, 120].gsub('"', "'")}
        # Pure component (stdio JSON ABI, ADR-0001): reads {"fields": {...}} on
        # stdin, writes {"value": ..., "type": "Message"} on stdout.
        class #{class_name}
          def self.run(fields : Hash(String, JSON::Any)) : JSON::Any
            text = fields["text"]?.try(&.as_s?) || ""
            JSON::Any.new({"value" => JSON::Any.new(text), "type" => JSON::Any.new("Message")})
          end
        end

        request = JSON.parse(STDIN.gets_to_end)
        fields = request["fields"]?.try(&.as_h?) || ({} of String => JSON::Any)
        STDOUT << #{class_name}.run(fields).to_json
        STDOUT.flush
        CRYSTAL
      JSON::Any.new({
        "patch"  => JSON::Any.new(nil),
        "issues" => JSON::Any.new([] of JSON::Any),
        "source" => JSON::Any.new(source),
        "mode"   => JSON::Any.new("component"),
      })
    end
  end
end

# POST /api/v1/assistant/draft — {prompt} -> validated patch or component source.
post "/api/v1/assistant/draft" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  body = Crysflow::RunRoutes.body_json(env)
  prompt = body["prompt"]?.try(&.as_s?) ||
           (raise Crysflow::BadRequestError.new("prompt is required"))
  Crysflow::Assistant.draft(prompt).to_json
end
