require "./spec_helper"

describe Crysflow::Logging do
  it "parses level names case-insensitively" do
    Crysflow::Logging.level_for("debug").should eq(Log::Severity::Debug)
    Crysflow::Logging.level_for("INFO").should eq(Log::Severity::Info)
    Crysflow::Logging.level_for("Warn").should eq(Log::Severity::Warn)
    Crysflow::Logging.level_for("error").should eq(Log::Severity::Error)
  end

  it "rejects unknown levels" do
    expect_raises(ArgumentError, /unknown log level/) do
      Crysflow::Logging.level_for("chatty")
    end
  end

  it "builds one parseable JSON line with the standard fields" do
    line = Crysflow::Logging.json_line(Log::Severity::Warn, "slow", {
      "duration_ms" => JSON::Any.new(123),
    })
    parsed = JSON.parse(line)
    parsed["level"].as_s.should eq("warn")
    parsed["msg"].as_s.should eq("slow")
    parsed["service"].as_s.should eq("crysflow")
    parsed["duration_ms"].as_i.should eq(123)
    parsed["ts"].as_s.should_not be_empty
  end

  it "generates unique request ids" do
    a = Crysflow::Logging.new_request_id
    b = Crysflow::Logging.new_request_id
    a.should_not eq(b)
    a.size.should eq(36) # UUID text form
  end
end
