# Typed JSON error responses (IMPLEMENTATION_1_2.md §1.3/§1.6).

# Crysflow::Error subclasses keep their status and body shape.
error Crysflow::Error do |env, ex|
  err = ex.as(Crysflow::Error)
  env.response.content_type = "application/json"
  env.response.status_code = err.status
  err.to_json
end

error 404 do |env, _ex|
  env.response.content_type = "application/json"
  Crysflow::NotFoundError.new("No route for #{env.request.method} #{env.request.path}").to_json
end

error 405 do |env, _ex|
  env.response.content_type = "application/json"
  Crysflow::MethodNotAllowedError.new("Method #{env.request.method} not allowed for #{env.request.path}").to_json
end

error 500 do |env, _ex|
  env.response.content_type = "application/json"
  env.response.status_code = 500
  Crysflow::Error.new(500, "Internal server error").to_json
end
