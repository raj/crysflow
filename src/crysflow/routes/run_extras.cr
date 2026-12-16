require "json"

module Crysflow
  # Playground memory, single-vertex runs and editor presence
  # (IMPLEMENTATION_3_14.md §5/§6 leftovers).
  module RunExtras
    def self.message_json(message : LangChain::Core::Message) : Hash(String, JSON::Any)
      {
        "role"    => JSON::Any.new(message.role.to_s),
        "content" => JSON::Any.new(message.content),
      }
    end

    def self.history_for(flow_id : String, session_id : String) : LangChain::Memory::BaseChatHistory
      Components::ChatMemoryComponent.history_for(flow_id, session_id, 100)
    end
  end
end

# --- Playground memory ----------------------------------------------------

get "/api/v1/run/:flow_id/memory" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_auth!(env) if Crysflow::ApiKeys.auth_required?
  flow = Crysflow::RunRoutes.find_flow(env)
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  session_id = env.params.query["session_id"]? || "default"
  messages = Crysflow::RunExtras.history_for(flow.id || flow.name, session_id).messages
  {"session_id" => JSON::Any.new(session_id),
   "messages"   => JSON::Any.new(messages.map { |m| JSON::Any.new(Crysflow::RunExtras.message_json(m)) })}.to_json
end

put "/api/v1/run/:flow_id/memory" do |env|
  env.response.content_type = "application/json"
  flow = Crysflow::RunRoutes.find_flow(env)
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  body = Crysflow::RunRoutes.body_json(env)
  session_id = body["session_id"]?.try(&.as_s?) || env.params.query["session_id"]? || "default"
  history = Crysflow::RunExtras.history_for(flow.id || flow.name, session_id)
  history.clear
  (body["messages"]?.try(&.as_a?) || [] of JSON::Any).each do |raw|
    obj = raw.as_h? || next
    role = obj["role"]?.try(&.as_s?) || "user"
    content = obj["content"]?.try(&.as_s?) || ""
    case role
    when "system"    then history.add_message(LangChain::Core::SystemMessage.new(content))
    when "assistant" then history.add_message(LangChain::Core::AIMessage.new(content))
    else                  history.add_message(LangChain::Core::HumanMessage.new(content))
    end
  end
  {"session_id" => JSON::Any.new(session_id), "count" => JSON::Any.new(history.messages.size)}.to_json
end

delete "/api/v1/run/:flow_id/memory" do |env|
  env.response.content_type = "application/json"
  flow = Crysflow::RunRoutes.find_flow(env)
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  session_id = env.params.query["session_id"]? || "default"
  Crysflow::RunExtras.history_for(flow.id || flow.name, session_id).clear
  {"cleared" => JSON::Any.new(session_id)}.to_json
end

# --- Single vertex run (editor header "Run component") -------------------

post "/api/v1/run/:flow_id/vertex/:vertex_id" do |env|
  env.response.content_type = "application/json"
  flow = Crysflow::RunRoutes.find_flow(env)
  Crysflow::ApiKeys.authorize!(env, flow.id || flow.name, flow.name)
  vertex_id = env.params.url["vertex_id"]
  node = flow.graph.node(vertex_id) ||
         (raise Crysflow::NotFoundError.new("vertex #{vertex_id.inspect} not found"))
  body = Crysflow::RunRoutes.body_json(env)
  context = Crysflow::RunRoutes.build_context(flow, body)

  output_name = body["output"]?.try(&.as_s?) ||
                node.selected_output || node.outputs.first?.try(&.name) || ""

  # Edge inputs may be supplied inline: {"inputs": {"field": value}}.
  edge_inputs = {} of String => Array(Crysflow::Engine::PortValue)
  if raw_inputs = body["inputs"]?.try(&.as_h?)
    raw_inputs.each do |field_name, value|
      edge_inputs[field_name] = [Crysflow::Engine::PortValue.new("Data", value)]
    end
  end

  inputs = Crysflow::Engine::VertexRunner.resolve_inputs(node, edge_inputs, context)
  events = [] of Crysflow::Engine::RunEvent
  lock = Channel(Nil).new(1)
  lock.send(nil)
  emit = ->(event : Crysflow::Engine::RunEvent) {
    lock.receive
    begin
      events << event
    ensure
      lock.send(nil)
    end
    nil
  }
  value = Crysflow::Engine::VertexRunner.call(
    node, output_name, inputs, context, Crysflow::Engine.default_registry, emit)
  {
    "vertex_id" => JSON::Any.new(vertex_id),
    "output"    => value.to_json_value,
    "type"      => JSON::Any.new(value.type),
    "events"    => JSON::Any.new(events.map { |e| JSON::Any.new(e.to_json_object) }),
  }.to_json
end

# --- Editor presence (concurrent editing, §5 P2) --------------------------
#
# WebSocket hub: clients join with ?flow_id=…&user=…; every message is
# rebroadcast to the other members of the same flow room. Presence only —
# merge policy lives in the editor (last-write-wins per node via the
# version token on save).

module Crysflow
  module PresenceHub
    @@rooms = {} of String => Set(Channel(String))
    @@mutex = Mutex.new

    def self.join(flow_id : String, channel : Channel(String)) : Nil
      @@mutex.synchronize do
        room = @@rooms[flow_id] ||= Set(Channel(String)).new
        room.add(channel)
      end
      nil
    end

    def self.leave(flow_id : String, channel : Channel(String)) : Nil
      @@mutex.synchronize do
        if room = @@rooms[flow_id]?
          room.delete(channel)
          @@rooms.delete(flow_id) if room.empty?
        end
      end
      nil
    end

    def self.broadcast(flow_id : String, from : Channel(String), text : String) : Nil
      targets = @@mutex.synchronize do
        room = @@rooms[flow_id]?
        room ? room.reject { |ch| ch == from } : [] of Channel(String)
      end
      targets.each do |channel|
        begin
          channel.send(text)
        rescue
          leave(flow_id, channel)
        end
      end
      nil
    end

    def self.members(flow_id : String) : Int32
      @@mutex.synchronize { @@rooms[flow_id]?.try(&.size) || 0 }
    end

    def self.clear : Nil
      @@mutex.synchronize { @@rooms.clear }
      nil
    end
  end
end

ws "/api/v1/flows/:flow_id/presence" do |socket, env|
  # Presence is an authenticated surface: a signed-in session or a valid
  # API key is required before joining a room.
  Crysflow::Auth.require_auth!(env)
  if Crysflow::ApiKeys.auth_required? && Crysflow::Auth.current_user(env).nil?
    raise Crysflow::UnauthorizedError.new("authentication required")
  end

  flow_id = env.params.url["flow_id"]
  # Identity comes from the session/API-key context, never from the query
  # string (a query-supplied identity is spoofable).
  user = Crysflow::Auth.current_user(env).try(&.username) ||
         (env.request.headers["x-api-key"]?.try { |k| Crysflow::ApiKeys.hash_key(k)[0, 12] } || "anonymous")
  outbox = Channel(String).new(64)
  Crysflow::PresenceHub.join(flow_id, outbox)

  spawn do
    loop do
      message = outbox.receive
      socket.send(message)
    end
  rescue
    # socket closed
  ensure
    Crysflow::PresenceHub.leave(flow_id, outbox)
  end

  socket.on_close do
    Crysflow::PresenceHub.leave(flow_id, outbox)
  end

  socket.on_message do |message|
    envelope = JSON::Any.new({
      "type"    => JSON::Any.new("presence"),
      "flow_id" => JSON::Any.new(flow_id),
      "user"    => JSON::Any.new(user),
      "payload" => JSON::Any.new(message.to_s),
      "ts"      => JSON::Any.new(Time.utc.to_rfc3339),
    }).to_json
    Crysflow::PresenceHub.broadcast(flow_id, outbox, envelope)
  end
end
