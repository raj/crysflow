require "../support/app"

describe "OpenAPI document" do
  before_all do
    configure_test_app
  end

  it "serves a parseable OpenAPI 3.1 document at /api/v1/openapi.json" do
    response = json_request("GET", "/api/v1/openapi.json")
    response.status.should eq(200)
    response.json["openapi"].as_s.should eq("3.1.0")
    response.json["info"]["title"].as_s.should eq("CrysFlow API")
  end

  it "documents every foundations route" do
    document = Crysflow::OpenAPI.document
    paths = document["paths"].as_h.keys
    paths.should contain("/health")
    paths.should contain("/api/v1/version")
    paths.should contain("/api/v1/openapi.json")
    paths.should contain("/api/v1/schemas/flow")
  end

  it "serves the committed flow schema verbatim at /api/v1/schemas/flow" do
    response = call_request_on_app(HTTP::Request.new("GET", "/api/v1/schemas/flow"))
    response.status_code.should eq(200)
    response.body.should eq(File.read("schemas/flow-v1.schema.json"))
    JSON.parse(response.body)["title"].as_s.should eq("CrysFlow flow export (v1)")
  end
end
