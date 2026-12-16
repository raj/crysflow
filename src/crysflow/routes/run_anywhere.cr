require "json"

module Crysflow
  # Run-anywhere surfaces (IMPLEMENTATION_3_14.md §8) + the §10 settings
  # endpoints they depend on (api keys, global variables).
  module RunAnywhere
    def self.base_url(env : HTTP::Server::Context) : String
      host = env.request.headers["X-Forwarded-Host"]? || env.request.headers["Host"]? || "localhost:3000"
      scheme = env.request.headers["X-Forwarded-Proto"]? || (env.request.path.starts_with?("https") ? "https" : "http")
      "#{scheme}://#{host}"
    end

    def self.find_by_endpoint(endpoint : String) : Flow::Flow?
      FlowRoutes.repository.list.find { |f| f.webhook && f.endpoint_name == endpoint }
    end

    def self.run_flow(flow : Flow::Flow, body : JSON::Any) : Hash(String, JSON::Any)
      context = RunRoutes.build_context(flow, body)
      recorder = RunRecorder.new(Server.database, flow.id || flow.name,
        context.run_id, context.session_id)
      result = Engine::Executor.execute(flow, Engine.default_registry, context) do |event|
        recorder.call(event)
      end
      result.outputs
    end
  end
end

# --- snippets -----------------------------------------------------------

get "/api/v1/flows/:id/snippets" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  flow = Crysflow::FlowRoutes.repository.get(id) ||
         (raise Crysflow::NotFoundError.new("flow #{id.inspect} not found"))
  snippets = Crysflow::Snippets.for_flow(flow.id || flow.name, Crysflow::RunAnywhere.base_url(env))
  mapping = {} of String => JSON::Any
  snippets.each { |k, v| mapping[k] = JSON::Any.new(v) }
  {"snippets" => JSON::Any.new(mapping)}.to_json
end

# --- webhook ------------------------------------------------------------

post "/api/v1/webhook/:endpoint" do |env|
  env.response.content_type = "application/json"
  endpoint = env.params.url["endpoint"]
  flow = Crysflow::RunAnywhere.find_by_endpoint(endpoint) ||
         (raise Crysflow::NotFoundError.new("no webhook flow for endpoint #{endpoint.inspect}"))
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  body = Crysflow::RunRoutes.body_json(env)
  outputs = Crysflow::RunAnywhere.run_flow(flow, body)
  {"outputs" => JSON::Any.new(outputs)}.to_json
end

# --- files --------------------------------------------------------------

post "/api/v1/flows/:id/files" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  name = body["name"]?.try(&.as_s?) ||
         (raise Crysflow::BadRequestError.new("file name is required"))
  content = body["content"]?.try(&.as_s?) || ""
  id = Crysflow::FlowFiles.store(Crysflow::Server.database, env.params.url["id"], name, content)
  env.response.status_code = 201
  {"id" => JSON::Any.new(id), "name" => JSON::Any.new(name)}.to_json
end

get "/api/v1/flows/:id/files" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  files = Crysflow::FlowFiles.list(Crysflow::Server.database, env.params.url["id"])
  {"files" => JSON::Any.new(files.map do |(id, path, mime)|
    JSON::Any.new({"id" => JSON::Any.new(id), "name" => JSON::Any.new(path),
                   "mime_type" => mime ? JSON::Any.new(mime) : JSON::Any.new(nil)})
  end)}.to_json
end

delete "/api/v1/files/:id" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  deleted = Crysflow::FlowFiles.delete(Crysflow::Server.database, id)
  unless deleted
    raise Crysflow::NotFoundError.new("file #{id.inspect} not found")
  end
  {"deleted" => JSON::Any.new(id)}.to_json
end

# --- MCP server (flow-as-tool, HTTP JSON-RPC) ---------------------------

post "/api/v1/mcp" do |env|
  env.response.content_type = "application/json"
  # MCP tool execution goes through the same key gate as run endpoints.
  Crysflow::ApiKeys.authorize_admin!(env)
  request = Crysflow::RunRoutes.body_json(env)
  flows = Crysflow::FlowRoutes.repository.list
  response = Crysflow::McpServer.handle(request, flows, ->(flow : Crysflow::Flow::Flow, arguments : JSON::Any) {
    Crysflow::RunAnywhere.run_flow(flow, arguments)
  })
  response ? response.to_json : ""
end

get "/api/v1/mcp" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  flows = Crysflow::FlowRoutes.repository.list
  Crysflow::McpServer.tools_list(flows).to_json
end

# --- embed widget -------------------------------------------------------

get "/embed.js" do |env|
  env.response.content_type = "application/javascript"
  <<-JS
  (function () {
    var host = document.currentScript && document.currentScript.dataset;
    var flowId = (host && host.flowId) || "";
    var apiKey = (host && host.apiKey) || "";
    var base = (host && host.base) || window.location.origin;
    if (!document.getElementById("crysflow-widget")) {
      var box = document.createElement("div");
      box.id = "crysflow-widget";
      box.style.cssText = "position:fixed;right:16px;bottom:16px;width:340px;max-width:90vw;background:#fff;border:1px solid #ddd;border-radius:12px;box-shadow:0 8px 30px rgba(0,0,0,.15);font-family:system-ui,sans-serif;z-index:9999";
      var header = document.createElement("div");
      header.style.cssText = "padding:10px 14px;border-bottom:1px solid #eee;font-weight:600";
      header.textContent = "CrysFlow chat";
      var log = document.createElement("div");
      log.id = "crysflow-messages";
      log.style.cssText = "max-height:300px;overflow:auto;padding:10px 14px";
      var form = document.createElement("form");
      form.id = "crysflow-form";
      form.style.cssText = "display:flex;gap:6px;padding:10px;border-top:1px solid #eee";
      var input = document.createElement("input");
      input.id = "crysflow-input";
      input.style.flex = "1";
      input.placeholder = "Type a message...";
      var button = document.createElement("button");
      button.type = "submit";
      button.textContent = "Send";
      form.appendChild(input);
      form.appendChild(button);
      box.appendChild(header);
      box.appendChild(log);
      box.appendChild(form);
      document.body.appendChild(box);
      var messages = log;
      function addLine(who, text) {
        var row = document.createElement("div");
        var bold = document.createElement("b");
        bold.textContent = who + ": ";
        row.appendChild(bold);
        row.appendChild(document.createTextNode(String(text)));
        messages.appendChild(row);
        messages.scrollTop = messages.scrollHeight;
      }
      form.addEventListener("submit", async function (e) {
        e.preventDefault();
        var text = input.value; if (!text) return;
        addLine("You", text);
        input.value = "";
        var res = await fetch(base + "/api/v1/run/" + flowId, {
          method: "POST",
          headers: { "Content-Type": "application/json", "x-api-key": apiKey },
          body: JSON.stringify({ input_value: text }),
        });
        var data = await res.json();
        var out = (data.outputs && Object.values(data.outputs)[0]) || "(no output)";
        addLine("AI", out);
      });
    }
  })();
  JS
end

# --- settings: api keys & global variables (§10 groundwork) -------------

get "/api/v1/api-keys" do |env|
  env.response.content_type = "application/json"
  keys = Crysflow::ApiKeys.list(Crysflow::Server.database)
  {"api_keys" => JSON::Any.new(keys.map do |(id, name, flow_id)|
    JSON::Any.new({"id" => JSON::Any.new(id), "name" => JSON::Any.new(name),
                   "flow_id" => flow_id ? JSON::Any.new(flow_id) : JSON::Any.new(nil)})
  end)}.to_json
end

post "/api/v1/api-keys" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  name = body["name"]?.try(&.as_s?) || "unnamed"
  flow_id = body["flow_id"]?.try(&.as_s?)
  id, plain = Crysflow::ApiKeys.create(Crysflow::Server.database, name, flow_id)
  env.response.status_code = 201
  {"id" => JSON::Any.new(id), "key" => JSON::Any.new(plain)}.to_json
end

delete "/api/v1/api-keys/:id" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  deleted = Crysflow::ApiKeys.revoke(Crysflow::Server.database, id)
  raise Crysflow::NotFoundError.new("api key #{id.inspect} not found") unless deleted

  {"deleted" => JSON::Any.new(id)}.to_json
end

get "/api/v1/variables" do |env|
  env.response.content_type = "application/json"
  vars = {} of String => JSON::Any
  Crysflow::Server.global_variables.each_key do |name|
    vars[name] = JSON::Any.new("•••")
  end
  {"variables" => JSON::Any.new(vars)}.to_json
end

post "/api/v1/variables" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  name = body["name"]?.try(&.as_s?) ||
         (raise Crysflow::BadRequestError.new("variable name is required"))
  value = body["value"]?.try(&.as_s?) || ""
  secret = body["secret"]?.try(&.as_bool?) || true
  Crysflow::GlobalVariables.set(Crysflow::Server.database, name, value, secret)
  {"name" => JSON::Any.new(name), "encrypted" => JSON::Any.new(secret)}.to_json
end

delete "/api/v1/variables/:name" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  name = env.params.url["name"]
  existed = Crysflow::GlobalVariables.delete(Crysflow::Server.database, name)
  raise Crysflow::NotFoundError.new("variable #{name.inspect} not found") unless existed

  {"deleted" => JSON::Any.new(name)}.to_json
end
