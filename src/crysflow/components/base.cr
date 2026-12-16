require "json"

module Crysflow::Components
  # Marker annotation: `@[Component] class … < Base`. Classes also call
  # `register_component` (dsl.cr), which registers them at boot: Crystal's
  # `finished` macro hooks run after `main`, so compile-time collection via
  # hooks is not usable for a runtime registry.
  annotation Component
  end

  # Base class of every built-in component. Subclasses annotate with
  # `@[Component]`, define `self.definition`, implement one
  # `__output_<name>` method per declared output, and declare their handler
  # table with `outputs_handler`.
  abstract class Base < Crysflow::Engine::Component
    # Subclasses must override this.
    def self.definition : Definition
      raise "abstract: #{self.name} must define self.definition"
    end

    # Real source file of the component class (compile-time __FILE__).
    # Used by the code-view/fork endpoints; overridden per subclass macro.
    def self.source_file : String
      __FILE__
    end

    def definition : JSON::Any
      JSON::Any.new(self.class.definition.to_flow_json)
    end

    # To be defined by subclasses via `Crysflow::Components.outputs_handler`.
    def __handlers : Hash(String, Proc(Crysflow::Engine::Inputs, Proc(JSON::Any, Nil), Crysflow::Engine::PortValue))
      {} of String => Proc(Crysflow::Engine::Inputs, Proc(JSON::Any, Nil), Crysflow::Engine::PortValue)
    end

    def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      definition = self.class.definition
      out = definition.outputs.find { |o| o.name == output }
      unless out
        available = definition.outputs.map(&.name).join(", ")
        raise Crysflow::UpstreamError.new(
          "component #{definition.name} has no output #{output.inspect} (available: #{available})",
          {"component" => JSON::Any.new(definition.name), "output" => JSON::Any.new(output)})
      end

      handler = __handlers[output]?
      unless handler
        raise Crysflow::UpstreamError.new(
          "component #{definition.name} does not implement output #{output.inspect} (declare it with outputs_handler)",
          {"component" => JSON::Any.new(definition.name), "output" => JSON::Any.new(output)})
      end
      handler.call(inputs, sink)
    end
  end

  # Defines `__handlers` dispatching to `__output_<name>` methods.
  #
  # ```
  # class Foo < Crysflow::Components::Base
  #   Crysflow::Components.outputs_handler("message")
  #
  #   def __output_message(inputs, sink)
  #     ...
  #   end
  # end
  # ```
  macro outputs_handler(*names)
    def __handlers : Hash(String, Proc(Crysflow::Engine::Inputs, Proc(JSON::Any, Nil), Crysflow::Engine::PortValue))
      {
        {% for name in names %}
          {{name.id.stringify}} => ->(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) { __output_{{name.id}}(inputs, sink) },
        {% end %}
      }
    end
  end

  # Registries of component definitions and factories, filled by annotated
  # classes at boot (each `@[Component]` class self-registers in its own
  # `finished` hook — see `register_component` in dsl.cr).
  module Registry
    @@definitions = {} of String => Definition
    @@factories = {} of String => Proc(Engine::Component)

    def self.definitions : Hash(String, Definition)
      @@definitions
    end

    def self.get(type : String) : Definition?
      @@definitions[type]?
    end

    def self.factory(type : String) : Proc(Engine::Component)?
      @@factories[type]?
    end

    def self.register(definition : Definition, factory : Proc(Engine::Component)) : Nil
      @@definitions[definition.name] = definition
      @@factories[definition.name] = factory
      nil
    end

    def self.register_factory_only(type : String, factory : Proc(Engine::Component)) : Nil
      @@factories[type] = factory
      nil
    end

    @@sources = {} of String => String

    # Real Crystal source of a built-in component class, when the class
    # recorded its __FILE__ via `source_file` (see Base).
    def self.source_for(type : String) : String
      @@sources[type]? || ""
    end

    def self.register_source(type : String, source : String) : Nil
      @@sources[type] = source
      nil
    end

    def self.all : Array(Definition)
      @@definitions.values.sort_by { |d| {d.category, d.name} }
    end

    def self.by_category : Hash(String, Array(Definition))
      grouped = Hash(String, Array(Definition)).new { |h, k| h[k] = [] of Definition }
      all.each { |d| grouped[d.category] << d }
      grouped
    end

    def self.engine_registry : Engine::Registry
      @@factories.dup
    end

    def self.clear : Nil
      @@definitions.clear
      @@factories.clear
      nil
    end
  end
end
