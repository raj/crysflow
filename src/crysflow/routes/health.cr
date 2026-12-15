# GET /health — liveness + database reachability (IMPLEMENTATION_1_2.md §1.7).
get "/health" do |env|
  env.response.content_type = "application/json"
  begin
    Crysflow::Server.database.scalar("SELECT 1")
    {status: "ok", db: "ok", version: Crysflow::VERSION}.to_json
  rescue
    env.response.status_code = 503
    {status: "degraded", db: "error", version: Crysflow::VERSION}.to_json
  end
end

# GET /api/v1/version — service and dependency versions.
get "/api/v1/version" do |env|
  env.response.content_type = "application/json"
  {
    name:      "crysflow",
    version:   Crysflow::VERSION,
    crystal:   Crystal::VERSION,
    langchain: LangChain::VERSION,
  }.to_json
end
