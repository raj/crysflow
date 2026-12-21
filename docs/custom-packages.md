# External component packages (LFX equivalent, §9 P2)

A Crystal shard can ship CrysFlow components by depending on `crysflow`
and registering definitions at boot through the same registry the
built-ins use.

## Authoring a package

```crystal
# shard.yml depends on crysflow (github: raj/crysflow)
require "crysflow"

module MyPackage
  @(Crysflow::Components::Component)
  class WeatherComponent < Crysflow::Components::Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("message")

    def self.definition : Crysflow::Components::Definition
      Crysflow::Components::DSL.definition(
        name: "Weather", display_name: "Weather",
        description: "Current weather for a city.",
        icon: "CloudSun", category: "Tools", bundle: "Weather",
        base_classes: ["Tool"],
        params: [
          Crysflow::Components::DSL.param("city", widget: "StrInput", type: "str", required: true),
        ],
        outputs: [Crysflow::Components::DSL.output("message", "__output_message", ["Tool"], tool_mode: true)],
        module_path: "MyPackage::WeatherComponent")
    end

    def __output_message(inputs, sink) ... end
  end
end
```

## Compatibility

- The package registers against `Crysflow::Components::Registry` — the
  editor discovers it via `GET /api/v1/components` like any built-in.
- `Definition#version` is the compatibility surface: flows snapshot it;
  the checker flags `update_ready` (additive) vs `update_available`
  (breaking: removed/renamed param or output).
- A package is loaded by requiring it from the server build (compile-time
  inclusion), the same trust model as built-ins. For untrusted code use
  the custom-component pipelines instead (WASM or native helper).

See `examples/custom-package/` for a runnable skeleton.
