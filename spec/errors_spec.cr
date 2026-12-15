require "./spec_helper"

describe Crysflow::Error do
  cases = [
    {Crysflow::BadRequestError.new("bad"), 400, "bad_request"},
    {Crysflow::NotFoundError.new("missing"), 404, "not_found"},
    {Crysflow::ConflictError.new("stale"), 409, "conflict"},
    {Crysflow::ValidationError.new("invalid graph"), 422, "validation_error"},
    {Crysflow::UpstreamError.new("provider down"), 502, "upstream_error"},
    {Crysflow::MethodNotAllowedError.new("nope"), 405, "method_not_allowed"},
    {Crysflow::UnauthorizedError.new("no key"), 401, "unauthorized"},
    {Crysflow::ForbiddenError.new("not yours"), 403, "forbidden"},
  ]

  cases.each do |(error, status, type)|
    it "#{error.class.name} maps to #{status}/#{type}" do
      error.status.should eq(status)

      parsed = JSON.parse(error.to_json)
      parsed["error"]["type"].as_s.should eq(type)
      parsed["error"]["message"].as_s.should eq(error.message)
      parsed["error"]["details"].as_h.should be_empty
    end
  end

  it "carries structured details" do
    details = {"issues" => JSON::Any.new([JSON::Any.new("cycle")])}
    error = Crysflow::ValidationError.new("invalid graph", details)

    parsed = JSON.parse(error.to_json)
    parsed["error"]["details"]["issues"][0].as_s.should eq("cycle")
  end
end
