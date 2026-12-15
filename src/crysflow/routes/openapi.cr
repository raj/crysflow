# OpenAPI document and flow schema endpoints (IMPLEMENTATION_1_2.md §1.8).
get "/api/v1/openapi.json" do |env|
  env.response.content_type = "application/json"
  Crysflow::OpenAPI.document.to_json
end

get "/api/v1/schemas/flow" do |env|
  env.response.content_type = "application/json"
  Crysflow::OpenAPI::FLOW_SCHEMA_JSON
end
