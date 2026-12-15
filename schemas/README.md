# Flow JSON schema (v1) — proposal

CrysFlow flows are stored and exported as a single JSON document,
[`flow-v1.schema.json`](flow-v1.schema.json) (JSON Schema draft 2020-12).
The format **deliberately mirrors Langflow's exported-flow JSON** so users,
tooling and a future Langflow importer map almost 1:1. Example:
[`../examples/flows/simple-agent.flow.json`](../examples/flows/simple-agent.flow.json).

## Shape (Langflow-compatible skeleton)

```jsonc
{
  "name": "Simple Agent (OpenRouter)",
  "description": "...",
  "id": "<uuid>", "tags": ["agent"], "icon": null, "icon_bg_color": null,
  "endpoint_name": null, "folder_id": null,
  "is_component": false, "locked": false,
  "mcp_enabled": false, "webhook": false, "a2a_enabled": false,
  "flow_type": "agent" | "workflow",
  "crysflow_version": "1.0",              // CrysFlow addition (Langflow has none at top level)
  "data": {
    "nodes": [ /* React-Flow nodes */ ],
    "edges": [ /* React-Flow edges */ ],
    "viewport": { "x": 0, "y": 0, "zoom": 1 }
  }
}
```

### Nodes

React-Flow-shaped, exactly like Langflow: `genericNode` for components,
`noteNode` for sticky notes. Node ids are `<ComponentName>-<shortid>`
(`ChatInput-A1b2C3`); `position`/`measured` carry the canvas layout.

```jsonc
{
  "id": "ChatInput-A1b2C3",
  "type": "genericNode",
  "position": { "x": 100, "y": 340 },
  "measured": { "width": 320, "height": 180 },
  "data": {
    "id": "ChatInput-A1b2C3",
    "type": "ChatInput",                 // component class name
    "showNode": true,
    "node": {                            // component definition snapshot
      "name": "ChatInput", "display_name": "Chat Input",
      "description": "...", "icon": "MessagesSquare",
      "base_classes": ["Message"],
      "field_order": ["input_value", "sender", "..."],
      "frozen": false, "tool_mode": false, "minimized": false,
      "crysflow_version": "1.0",
      "metadata": { "module": "CrysFlow::Components::IO::ChatInput",
                    "code_hash": "...", "runtime": "builtin | wasm | native-helper" },
      "template": {
        "_type": "Component",
        "input_value": {
          "_input_type": "MessageTextInput", "name": "input_value",
          "display_name": "Text", "info": "...", "type": "str",
          "value": "", "required": false, "show": true, "advanced": false,
          "multiline": true, "list": false, "input_types": ["Message"]
        }
        // ... one entry per component field
      },
      "outputs": [
        { "name": "message", "display_name": "Output Message",
          "method": "message_response", "types": ["Message"],
          "selected": "Message", "group_outputs": false,
          "cache": true, "tool_mode": true, "value": "__UNDEFINED__" }
      ]
    }
  }
}
```

### Edges

Langflow-compatible, including the React-Flow handle encoding: `data`
carries structured handles, and `sourceHandle`/`targetHandle` are the same
objects JSON-encoded with `"` replaced by `œ`; the edge `id` is
`xy-edge__<source><encodedSource>-<target><encodedTarget>`.

```jsonc
{
  "source": "ChatInput-A1b2C3", "target": "Agent-Agent1",
  "sourceHandle": "{œdataTypeœ:œChatInputœ,...}",
  "targetHandle": "{œfieldNameœ:œinput_valueœ,...}",
  "data": {
    "sourceHandle": { "dataType": "ChatInput", "id": "ChatInput-A1b2C3",
                      "name": "message", "output_types": ["Message"] },
    "targetHandle": { "fieldName": "input_value", "id": "Agent-Agent1",
                      "inputTypes": ["Message"], "type": "other" }
  },
  "id": "xy-edge__ChatInput-A1b2C3{œ...œ}-Agent-Agent1{œ...œ}",
  "className": "", "animated": false, "selected": false
}
```

## Crystal adaptations vs Langflow

| Topic | Langflow | CrysFlow v1 |
|---|---|---|
| Top level | `name, description, data, id, is_component, ...` | Same keys + `crysflow_version`, `flow_type`, `folder_id` |
| Component `code` field | Python source embedded in every node's template | Only custom components carry `code`; built-ins reference `metadata.module` (Crystal class path). `metadata.runtime` = `builtin` \| `wasm` \| `native-helper` (ADR-0001), `code_hash` = source hash |
| Output `method` | Python method name | Crystal method name the engine calls (`message_response`, `build_model`, …) |
| Secrets | `password: true` + literal `value` exported unless global-variable mode | `type: "secret"` + `global_variable: "OPENROUTER_API_KEY"` preferred; literal `value` omitted for secret fields |
| Template field types | `str/int/float/bool/code/other`, handle fields typed by data type | Same set + `prompt`, `json`, `file`, `secret` editor types |
| Versioning | `lf_version` per node | `crysflow_version` (top-level format + per-node definition snapshot) |

The schema is intentionally permissive (`additionalProperties` allowed
everywhere): Langflow exports carry many incidental fields, and CrysFlow
must tolerate its own future additive changes within major version 1.x.

## Database mapping (SQLite default, PostgreSQL via Docker)

Same logical schema on both engines; the flow graph lives in JSON:

| Table | Columns (logical types) |
|---|---|
| `flows` | `id` uuid PK, `name`, `description`, `tags` json, `data` json (this schema), `version` int, `is_component` bool, `locked` bool, `mcp_enabled` bool, `webhook` bool, `a2a_enabled` bool, `flow_type` text, `endpoint_name` text unique-null, `icon`, `icon_bg_color`, `folder_id` FK→folders, `owner_id` FK→users, `created_at`, `updated_at` |
| `folders` | `id` uuid PK, `name`, `description`, `owner_id` FK, timestamps |
| `flow_versions` | `id` uuid PK, `flow_id` FK, `data` json, `version` int, `created_at` (backups before component updates, restore points) |
| `users` | `id` uuid PK, `username` unique, `password_hash`, `is_superuser` bool, timestamps |
| `api_keys` | `id` uuid PK, `name`, `key_hash` (never stored in clear), `flow_id` FK nullable (per-flow keys), `user_id` FK, `created_at`, `last_used_at` |
| `global_variables` | `id` uuid PK, `name` unique, `value` text (encrypted at rest for secrets), `is_secret_current` bool, timestamps |
| `runs` | `id` uuid PK, `flow_id` FK, `session_id`, `status` (running/success/error), `inputs`/`outputs` json, `error` text, `tokens_in`/`tokens_out` int, `cost` float, `started_at`/`finished_at` |
| `vertex_logs` | `id` uuid PK, `run_id` FK, `vertex_id` text, `component_type` text, `inputs`/`outputs` json, `duration_ms` int, `error` text, `created_at` |
| `files` | `id` uuid PK, `flow_id` FK nullable, `path`, `mime_type`, `size` int, `created_at` |
| `chat_sessions` | `id` uuid PK, `flow_id` FK, `session_key` unique per flow, `messages` json, timestamps |

Dialect notes: uuids as native `uuid` (PG) / text (SQLite), JSON as
`jsonb`/`json` (PG) / text with `json` functions (SQLite), booleans native
(PG) / 0-1 integers (SQLite), timestamps `timestamptz` / ISO-8601 text.
One migration set, generated per dialect.

## Validating a flow file

```bash
pip install jsonschema   # or use any other JSON Schema validator
python3 -m jsonschema -i examples/flows/simple-agent.flow.json schemas/flow-v1.schema.json
```

Engine-level graph validation (port compatibility, cycles, required
fields filled or connected) is *semantic* validation layered on top of
this structural schema — it lives in the execution engine (TODO §2),
not in JSON Schema.
