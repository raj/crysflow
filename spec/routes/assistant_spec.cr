require "../support/app"

describe "assistant draft" do
  before_all do
    configure_test_app
    Crysflow::Components::Registry.boot!
  end

  it "drafts a validated Basic RAG patch from keywords" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/assistant/draft",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"prompt":"build a RAG retrieval pipeline"})))
    response.status_code.should eq(200)
    body = JSON.parse(response.body)
    body["patch"]["name"].as_s.should eq("Basic RAG")
    errors = body["issues"].as_a.select { |i| i["severity"].as_s == "error" }
    errors.should be_empty
  end

  it "drafts component source for custom component prompts" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/assistant/draft",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"prompt":"create a custom component that uppercases text"})))
    response.status_code.should eq(200)
    body = JSON.parse(response.body)
    body["patch"].raw.should be_nil
    body["source"].as_s.should contain("class")
    body["source"].as_s.should contain("STDIN.gets_to_end")
  end

  it "rejects empty prompts" do
    response = call_request_on_app(HTTP::Request.new("POST", "/api/v1/assistant/draft",
      HTTP::Headers{"Content-Type" => "application/json"}, %({})))
    response.status_code.should eq(400)
  end
end
