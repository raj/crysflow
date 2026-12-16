require "json"

module Crysflow
  # Flow CRUD + import/export routes (IMPLEMENTATION_3_14.md §7).
  module FlowRoutes
    def self.repository : FlowRepository
      FlowRepository.new(Server.database, Server.config.store)
    end

    # Auth gate for write/admin flow operations. Reads of a single flow by a
    # known id still go through run authorization when needed; mutations and
    # key management require a valid key whenever auth is on.
    def self.authorize_write!(env : HTTP::Server::Context) : Nil
      ApiKeys.authorize_admin!(env)
      nil
    end

    def self.authorize_flow!(env : HTTP::Server::Context, flow : Flow::Flow) : Nil
      ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
      nil
    end

    def self.parse_body(env : HTTP::Server::Context) : JSON::Any
      RunRoutes.body_json(env) # reuses the JSON body parser (+400 on malformed)
    end

    def self.flow_from_body(env : HTTP::Server::Context) : Flow::Flow
      body = parse_body(env)
      Flow::Flow.from_json(body)
    end

    def self.summary(flow : Flow::Flow, version : Int32? = nil) : Hash(String, JSON::Any)
      version ||= repository.version_of(flow.id.not_nil!) || 1
      {
        "id"          => JSON::Any.new(flow.id),
        "name"        => JSON::Any.new(flow.name),
        "description" => JSON::Any.new(flow.description),
        "tags"        => JSON::Any.new(flow.tags.map { |t| JSON::Any.new(t) }),
        "folder_id"   => flow.folder_id ? JSON::Any.new(flow.folder_id) : JSON::Any.new(nil),
        "flow_type"   => JSON::Any.new(flow.flow_type),
        "locked"      => JSON::Any.new(flow.locked),
        "mcp_enabled" => JSON::Any.new(flow.mcp_enabled),
        "webhook"     => JSON::Any.new(flow.webhook),
        "version"     => JSON::Any.new(version),
        "nodes"       => JSON::Any.new(flow.graph.nodes.size),
        "edges"       => JSON::Any.new(flow.graph.edges.size),
      }
    end

    # ZIP entry and download names must be flat file names: strip any path
    # separators / traversal from the (user-controlled) flow name.
    def self.safe_file_name(name : String) : String
      base = name.gsub(/[^A-Za-z0-9._-]+/, "_").strip("_")
      base = "flow" if base.empty? || base == "." || base == ".."
      base.ends_with?(".json") ? base : "#{base}.json"
    end

    def self.zip_bytes(flows : Array(Flow::Flow)) : Bytes
      entries = {} of String => String
      flows.each { |flow| entries[safe_file_name(flow.name)] = flow.to_json }
      ZipWriter.build(entries)
    end
  end
end

post "/api/v1/flows" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  flow = Crysflow::FlowRoutes.flow_from_body(env)
  created = Crysflow::FlowRoutes.repository.create(flow)
  env.response.status_code = 201
  {"flow" => JSON::Any.new(created.to_json_object)}.to_json
end

get "/api/v1/flows" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  search = env.params.query["search"]?
  folder_id = env.params.query["folder_id"]?
  flows = Crysflow::FlowRoutes.repository.list(search, folder_id)
  {"flows" => JSON::Any.new(flows.map { |f| JSON::Any.new(Crysflow::FlowRoutes.summary(f)) })}.to_json
end

get "/api/v1/flows/:id" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  repository = Crysflow::FlowRoutes.repository
  flow = repository.get(id) ||
         (raise Crysflow::NotFoundError.new("flow #{id.inspect} not found"))
  document = flow.to_json_object
  document["version"] = JSON::Any.new(repository.version_of(id) || 1)
  document.to_json
end

put "/api/v1/flows/:id" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  body = Crysflow::RunRoutes.body_json(env)
  expected = body["version_token"]?.try(&.as_i64?).try(&.to_i32)
  flow = Crysflow::Flow::Flow.from_json(body)
  flow.id = id
  begin
    updated = Crysflow::FlowRoutes.repository.update(flow, expected)
  rescue ex : Crysflow::FlowRepository::Conflict
    raise Crysflow::ConflictError.new(ex.message || "conflict")
  end
  document = updated.to_json_object
  document["version"] = JSON::Any.new(
    Crysflow::FlowRoutes.repository.version_of(id) || (expected || 0) + 1)
  document.to_json
end

delete "/api/v1/flows/:id" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  deleted = Crysflow::FlowRoutes.repository.delete(id)
  unless deleted
    raise Crysflow::NotFoundError.new("flow #{id.inspect} not found")
  end
  {"deleted" => JSON::Any.new(id)}.to_json
end

post "/api/v1/flows/:id/duplicate" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  body = Crysflow::RunRoutes.body_json(env)
  new_name = body["name"]?.try(&.as_s?)
  copy = Crysflow::FlowRoutes.repository.duplicate(id, new_name) ||
         (raise Crysflow::NotFoundError.new("flow #{id.inspect} not found"))
  env.response.status_code = 201
  {"flow" => JSON::Any.new(copy.to_json_object)}.to_json
end

get "/api/v1/flows/:id/download" do |env|
  id = env.params.url["id"]
  flow = Crysflow::FlowRoutes.repository.get(id) ||
         (raise Crysflow::NotFoundError.new("flow #{id.inspect} not found"))
  env.response.content_type = "application/json"
  env.response.headers["Content-Disposition"] = %(attachment; filename="#{Crysflow::FlowRoutes.safe_file_name(flow.name)}")
  flow.to_json
end

post "/api/v1/flows/download" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/zip"
  env.response.headers["Content-Disposition"] = %(attachment; filename="flows.zip")
  body = Crysflow::RunRoutes.body_json(env)
  ids = body.as_a?.try(&.map { |v| v.as_s? }.compact) || [] of String
  flows = ids.compact_map { |id| Crysflow::FlowRoutes.repository.get(id) }
  Crysflow::FlowRoutes.zip_bytes(flows)
end

post "/api/v1/flows/upload" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  # Body is either one flow document or {"flows": [doc, ...]}.
  documents = body["flows"]?.try(&.as_a?) || [body]
  # Validate everything first: a bad document anywhere aborts the whole
  # import instead of leaving earlier flows committed.
  parsed = documents.map { |doc| Crysflow::Flow::Flow.from_json(doc) }
  created = [] of String
  parsed.each do |flow|
    saved = Crysflow::FlowRoutes.repository.create(flow)
    created << saved.id.not_nil!
  end
  {"imported" => JSON::Any.new(created.map { |id| JSON::Any.new(id) })}.to_json
end

get "/api/v1/folders" do |env|
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  env.response.content_type = "application/json"
  folders = Crysflow::FlowRoutes.repository.list_folders.map do |(id, name, description)|
    JSON::Any.new({
      "id"          => JSON::Any.new(id),
      "name"        => JSON::Any.new(name),
      "description" => description ? JSON::Any.new(description) : JSON::Any.new(nil),
    })
  end
  {"folders" => JSON::Any.new(folders)}.to_json
end

post "/api/v1/folders" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  name = body["name"]?.try(&.as_s?) ||
         (raise Crysflow::BadRequestError.new("folder name is required"))
  description = body["description"]?.try(&.as_s?) || ""
  id = Crysflow::FlowRoutes.repository.create_folder(name, description)
  env.response.status_code = 201
  {"id" => JSON::Any.new(id), "name" => JSON::Any.new(name)}.to_json
end

delete "/api/v1/folders/:id" do |env|
  Crysflow::ApiKeys.authorize_admin!(env)
  env.response.content_type = "application/json"
  id = env.params.url["id"]
  deleted = Crysflow::FlowRoutes.repository.delete_folder(id)
  unless deleted
    raise Crysflow::NotFoundError.new("folder #{id.inspect} not found")
  end
  {"deleted" => JSON::Any.new(id)}.to_json
end
