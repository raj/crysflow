require "json"

module Crysflow::Components
  # DSL helpers building `Definition`s without macros. Component classes
  # write `self.definition` with these; the registry collects annotated
  # classes at compile time (see base.cr / registry.cr).
  module DSL
    # Builds a Param from keyword arguments.
    def self.param(
      name : String,
      widget : String = "StrInput",
      type : String = "str",
      display_name : String? = nil,
      default : JSON::Any? = nil,
      global_variable : String? = nil,
      required : Bool = false,
      show : Bool = true,
      advanced : Bool = false,
      list : Bool = false,
      options : Array(String)? = nil,
      input_types : Array(String)? = nil,
      info : String = "",
      password : Bool = false,
      tool_mode : Bool = false,
      multiline : Bool = false,
    ) : Param
      Param.new(
        name: name, widget: widget, type: type, display_name: display_name,
        default_value: default, global_variable: global_variable,
        required: required, show: show, advanced: advanced, list: list,
        options: options, input_types: input_types, info: info,
        password: password, tool_mode: tool_mode, multiline: multiline)
    end

    # Builds a handle (port) Param.
    def self.handle(
      name : String,
      types : Array(String),
      required : Bool = false,
      list : Bool = false,
      display_name : String? = nil,
      info : String = "",
    ) : Param
      Param.new(
        name: name, widget: "HandleInput", type: "other",
        display_name: display_name, required: required,
        input_types: types, list: list, info: info)
    end

    # Builds an OutputDef.
    def self.output(
      name : String,
      method : String,
      types : Array(String),
      display_name : String? = nil,
      selected : String? = nil,
      group_outputs : Bool = false,
      tool_mode : Bool = false,
    ) : OutputDef
      OutputDef.new(
        name: name, method: method, types: types,
        display_name: display_name, selected: selected,
        group_outputs: group_outputs, tool_mode: tool_mode)
    end

    # Builds a Definition.
    def self.definition(
      name : String,
      display_name : String? = nil,
      description : String = "",
      icon : String = "",
      documentation : String = "",
      category : String = "Core",
      bundle : String = "",
      base_classes : Array(String) = [] of String,
      params : Array(Param) = [] of Param,
      outputs : Array(OutputDef) = [] of OutputDef,
      runtime : String = "builtin",
      version : String = "1.0",
      module_path : String = "",
      frozen : Bool = false,
      legacy : Bool = false,
      beta : Bool = false,
    ) : Definition
      Definition.new(
        name: name, display_name: display_name, description: description,
        icon: icon, documentation: documentation, category: category,
        bundle: bundle, base_classes: base_classes, params: params,
        outputs: outputs, runtime: runtime, version: version,
        module_path: module_path, frozen: frozen, legacy: legacy, beta: beta)
    end
  end
end

# Explicit registration: call `register_component` inside every
# `@[Component] class … < Base`. It defines `self.register!` registering the
# class's definition and factory. `Server.configure` invokes the explicit
# `Registry.boot!` list (maintained alongside the components) before
# serving. Crystal 1.18's `finished` macro hooks run after `main` and a
# central hook cannot enumerate subclasses, so compile-time auto-collection
# is not usable for a runtime registry.
module Crysflow::Components
  macro register_component
    def self.register! : Nil
      Crysflow::Components::Registry.register(
        definition,
        -> { new.as(Crysflow::Engine::Component) })
      begin
        path = source_file
        if File.exists?(path)
          Crysflow::Components::Registry.register_source(definition.name, File.read(path))
        end
      rescue
        nil
      end
      nil
    end
  end

  module Registry
    # Explicit boot list: every built-in component class registers here.
    def self.boot! : Nil
      Crysflow::Components::McpToolsComponent.register!
      Crysflow::Components::WebhookInputComponent.register!
      Crysflow::Components::ChatMemoryComponent.register!
      Crysflow::Components::CalculatorComponent.register!
      Crysflow::Components::ApiRequestComponent.register!
      Crysflow::Components::FileToolsComponent.register!
      Crysflow::Components::AgentComponent.register!
      Crysflow::Components::LoopComponent.register!
      Crysflow::Components::ConditionalComponent.register!
      Crysflow::Components::MergeComponent.register!
      Crysflow::Components::DelayComponent.register!
      Crysflow::Components::CharacterTextSplitterComponent.register!
      Crysflow::Components::RecursiveTextSplitterComponent.register!
      Crysflow::Components::MarkdownTextSplitterComponent.register!
      Crysflow::Components::FileLoaderComponent.register!
      Crysflow::Components::CsvLoaderComponent.register!
      Crysflow::Components::PdfLoaderComponent.register!
      Crysflow::Components::UrlLoaderComponent.register!
      Crysflow::Components::DirectoryLoaderComponent.register!
      Crysflow::Components::VectorStoreComponent.register!
      Crysflow::Components::RetrieverComponent.register!
      Crysflow::Components::OpenAICompatibleModel.register!
      Crysflow::Components::OpenAIModel.register!
      Crysflow::Components::AnthropicModel.register!
      Crysflow::Components::OllamaModel.register!
      Crysflow::Components::EmbeddingsComponent.register!
      Crysflow::Components::PromptTemplateComponent.register!
      Crysflow::Components::FewShotPromptComponent.register!
      Crysflow::Components::StringParserComponent.register!
      Crysflow::Components::JsonParserComponent.register!
      Crysflow::Components::StructuredOutputComponent.register!
      Crysflow::Components::TypeConvertComponent.register!
      Crysflow::Engine::ChatInputComponent.register!
      Crysflow::Engine::ChatOutputComponent.register!
      Crysflow::Engine::TextInputComponent.register!
      Crysflow::Engine::TextOutputComponent.register!
      Crysflow::Engine::EchoLLMComponent.register!
      nil
    end
  end
end
