require "../support/app"

describe "health and version endpoints" do
  before_all do
    configure_test_app
  end

  it "GET /health reports ok with a reachable database" do
    response = json_request("GET", "/health")
    response.status.should eq(200)
    response.json["status"].as_s.should eq("ok")
    response.json["db"].as_s.should eq("ok")
    response.json["version"].as_s.should eq(Crysflow::VERSION)
    response.headers["X-Request-Id"].should_not be_nil
  end

  it "GET /health reports degraded (503) when the database is unreachable" do
    # A closed pool silently reconnects, so simulate unreachability with
    # no database configured (the route rescues and answers 503).
    Crysflow::Server.database = nil
    begin
      response = json_request("GET", "/health")
      response.status.should eq(503)
      response.json["status"].as_s.should eq("degraded")
      response.json["db"].as_s.should eq("error")
    ensure
      configure_test_app
    end
  end

  it "GET /api/v1/version exposes service and dependency versions" do
    response = json_request("GET", "/api/v1/version")
    response.status.should eq(200)
    response.json["name"].as_s.should eq("crysflow")
    response.json["version"].as_s.should eq(Crysflow::VERSION)
    response.json["crystal"].as_s.should_not be_empty
    response.json["langchain"].as_s.should eq(LangChain::VERSION)
  end

  it "unknown routes answer the typed 404 body" do
    response = json_request("GET", "/nope")
    response.status.should eq(404)
    response.json["error"]["type"].as_s.should eq("not_found")
  end

  it "wrong method answers 405 with the typed body" do
    response = json_request("POST", "/health")
    response.status.should eq(405)
    response.json["error"]["type"].as_s.should eq("method_not_allowed")
  end
end
