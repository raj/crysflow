require "json"

module Crysflow
  # Custom components, encrypted variables and bundles (IMPLEMENTATION_3_14.md §9/§10).
  module CustomRoutes
    def self.guard_custom_allowed! : Nil
      config = Server.config
      unless config.allow_custom_components
        raise Crysflow::ForbiddenError.new("custom components are disabled (CRYSFLOW_ALLOW_CUSTOM_COMPONENTS=false)")
      end
      nil
    end
  end
end

# --- components: code view / fork ---------------------------------------

get "/api/v1/components/:type/source" do |env|
  env.response.content_type = "application/json"
  type = env.params.url["type"]
  definition = Crysflow::Components::Registry.get(type) ||
               (raise Crysflow::NotFoundError.new("component #{type.inspect} not found"))
  source = Crysflow::Components::Registry.source_for(type)
  if source.empty?
    env.response.status_code = 501
    {"error" => JSON::Any.new({
      "type"    => JSON::Any.new("source_unavailable"),
      "message" => JSON::Any.new("source is not embedded for this component (custom components carry their own source)"),
    })}.to_json
  else
    {"type" => JSON::Any.new(type), "source" => JSON::Any.new(source),
     "runtime" => JSON::Any.new(definition.runtime)}.to_json
  end
end

post "/api/v1/components/:type/fork" do |env|
  env.response.content_type = "application/json"
  Crysflow::CustomRoutes.guard_custom_allowed!
  Crysflow::ApiKeys.authorize_admin!(env)
  type = env.params.url["type"]
  definition = Crysflow::Components::Registry.get(type) ||
               (raise Crysflow::NotFoundError.new("component #{type.inspect} not found"))
  source = Crysflow::Components::Registry.source_for(type)
  env.response.status_code = 201
  {"type" => JSON::Any.new(type), "source" => JSON::Any.new(source)}.to_json
end

# --- custom components: compile-on-save ---------------------------------

post "/api/v1/custom-components/compile" do |env|
  env.response.content_type = "application/json"
  Crysflow::CustomRoutes.guard_custom_allowed!
  Crysflow::ApiKeys.authorize_admin!(env)
  body = Crysflow::RunRoutes.body_json(env)
  source = body["source"]?.try(&.as_s?) ||
           (raise Crysflow::BadRequestError.new("source is required"))
  runtime = body["runtime"]?.try(&.as_s?) || "native"
  artifact = Crysflow::CustomComponents.compile(source, runtime)
  {"hash"   => JSON::Any.new(artifact.hash),
   "wasm"   => artifact.wasm_path ? JSON::Any.new(artifact.wasm_path) : JSON::Any.new(nil),
   "binary" => artifact.binary_path ? JSON::Any.new(artifact.binary_path) : JSON::Any.new(nil)}.to_json
end

post "/api/v1/custom-components/invoke" do |env|
  env.response.content_type = "application/json"
  Crysflow::CustomRoutes.guard_custom_allowed!
  Crysflow::ApiKeys.authorize_admin!(env)
  body = Crysflow::RunRoutes.body_json(env)
  source = body["source"]?.try(&.as_s?) ||
           (raise Crysflow::BadRequestError.new("source is required"))
  runtime = body["runtime"]?.try(&.as_s?) || "native"
  payload = body["payload"]? || JSON::Any.new({} of String => JSON::Any)
  artifact = Crysflow::CustomComponents.compile(source, runtime)
  result = Crysflow::CustomComponents.invoke(artifact, runtime, payload)
  {"result" => result}.to_json
end

# --- encrypted global variables (§10) ------------------------------------

put "/api/v1/variables/:name" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  name = env.params.url["name"]
  value = body["value"]?.try(&.as_s?) || ""
  secret_raw = body["secret"]?
  secret = secret_raw ? (secret_raw.as_bool? || true) : true
  Crysflow::GlobalVariables.set(Crysflow::Server.database, name, value, secret)
  {"name" => JSON::Any.new(name), "encrypted" => JSON::Any.new(secret)}.to_json
end
