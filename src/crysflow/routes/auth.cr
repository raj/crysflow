require "json"

module Crysflow
  # Auth endpoints (§10): login/logout, current user, user management.
  module AuthRoutes
    def self.user_json(user : Auth::User) : Hash(String, JSON::Any)
      {
        "id"           => JSON::Any.new(user.id),
        "username"     => JSON::Any.new(user.username),
        "is_superuser" => JSON::Any.new(user.is_superuser),
      }
    end
  end
end

post "/api/v1/auth/login" do |env|
  env.response.content_type = "application/json"
  body = Crysflow::RunRoutes.body_json(env)
  username = body["username"]?.try(&.as_s?) || ""
  password = body["password"]?.try(&.as_s?) || ""
  user = Crysflow::Auth.authenticate(Crysflow::Server.database, username, password) ||
         (raise Crysflow::UnauthorizedError.new("invalid username or password"))
  Crysflow::Auth.set_session_cookie(env, user.id)
  Crysflow::AuthRoutes.user_json(user).to_json
end

post "/api/v1/auth/logout" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.clear_session_cookie(env)
  {"ok" => JSON::Any.new(true)}.to_json
end

get "/api/v1/auth/me" do |env|
  env.response.content_type = "application/json"
  user = Crysflow::Auth.current_user(env)
  unless user
    raise Crysflow::UnauthorizedError.new("not authenticated")
  end
  Crysflow::AuthRoutes.user_json(user).to_json
end

get "/api/v1/users" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_admin!(env)
  users = Crysflow::Auth.list_users(Crysflow::Server.database)
  {"users" => JSON::Any.new(users.map { |u| JSON::Any.new(Crysflow::AuthRoutes.user_json(u)) })}.to_json
end

post "/api/v1/users" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_admin!(env)
  body = Crysflow::RunRoutes.body_json(env)
  username = body["username"]?.try(&.as_s?) || ""
  password = body["password"]?.try(&.as_s?) || ""
  is_superuser = body["is_superuser"]?.try(&.as_bool?) || false
  user = Crysflow::Auth.create_user(Crysflow::Server.database, username, password, is_superuser)
  env.response.status_code = 201
  Crysflow::AuthRoutes.user_json(user).to_json
end

delete "/api/v1/users/:id" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_admin!(env)
  id = env.params.url["id"]
  actor = Crysflow::Auth.current_user(env)
  if actor && actor.id == id
    raise Crysflow::BadRequestError.new("cannot delete your own account")
  end
  deleted = Crysflow::Auth.delete_user(Crysflow::Server.database, id)
  raise Crysflow::NotFoundError.new("user #{id.inspect} not found") unless deleted

  {"deleted" => JSON::Any.new(id)}.to_json
end

put "/api/v1/users/:id/password" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_admin!(env)
  id = env.params.url["id"]
  body = Crysflow::RunRoutes.body_json(env)
  password = body["password"]?.try(&.as_s?) || ""
  updated = Crysflow::Auth.set_password(Crysflow::Server.database, id, password)
  raise Crysflow::NotFoundError.new("user #{id.inspect} not found") unless updated

  {"ok" => JSON::Any.new(true)}.to_json
end

put "/api/v1/users/:id/superuser" do |env|
  env.response.content_type = "application/json"
  Crysflow::Auth.require_admin!(env)
  id = env.params.url["id"]
  body = Crysflow::RunRoutes.body_json(env)
  value = body["is_superuser"]?.try(&.as_bool?) || false
  updated = Crysflow::Auth.set_superuser(Crysflow::Server.database, id, value)
  raise Crysflow::NotFoundError.new("user #{id.inspect} not found") unless updated

  {"ok" => JSON::Any.new(true)}.to_json
end
