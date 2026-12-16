require "./spec_helper"
require "file_utils"

describe Crysflow::Config do
  it "applies the defaults" do
    config = Crysflow::Config.from_env({"CRYSFLOW_SECRET_KEY" => valid_key}, dotenv_path: nil)
    config.host.should eq("0.0.0.0")
    config.port.should eq(3000)
    config.env.should eq("development")
    config.store.should eq(Crysflow::Config::Store::Sqlite)
    config.database_url.should eq("./crysflow.db")
    config.allow_custom_components.should be_false # secure by default (opt-in only)
    config.auth_required.should be_false           # test env stays open for specs
    config.allow_code_execution.should be_false
  end

  it "reads every CRYSFLOW_* variable" do
    config = Crysflow::Config.from_env({
      "CRYSFLOW_HOST"                    => "127.0.0.1",
      "CRYSFLOW_PORT"                    => "8080",
      "CRYSFLOW_ENV"                     => "production",
      "CRYSFLOW_DATABASE_URL"            => "postgres://u:p@localhost:5432/crysflow",
      "CRYSFLOW_SECRET_KEY"              => valid_key,
      "CRYSFLOW_ALLOW_CUSTOM_COMPONENTS" => "false",
      "CRYSFLOW_ALLOW_CODE_EXECUTION"    => "true",
    }, dotenv_path: nil)
    config.host.should eq("127.0.0.1")
    config.port.should eq(8080)
    config.env.should eq("production")
    config.store.should eq(Crysflow::Config::Store::Postgres)
    config.allow_custom_components.should be_false
    config.allow_code_execution.should be_true
  end

  it "infers the store from the URL scheme and lets CRYSFLOW_STORE win" do
    pg = Crysflow::Config.from_env(base_env({"CRYSFLOW_DATABASE_URL" => "postgresql://h/db"}), dotenv_path: nil)
    pg.store.should eq(Crysflow::Config::Store::Postgres)

    forced = Crysflow::Config.from_env(base_env({
      "CRYSFLOW_DATABASE_URL" => "postgres://h/db",
      "CRYSFLOW_STORE"        => "sqlite",
    }), dotenv_path: nil)
    forced.store.should eq(Crysflow::Config::Store::Sqlite)
  end

  it "accepts base64 and hex secret keys of 32 bytes" do
    Crysflow::Config.from_env(base_env({"CRYSFLOW_SECRET_KEY" => "00" * 32}), dotenv_path: nil)
    Crysflow::Config.from_env(base_env({"CRYSFLOW_SECRET_KEY" => valid_key}), dotenv_path: nil)
  end

  it "rejects invalid port, store, boolean and secret key" do
    expect_raises(Crysflow::Config::Error, /CRYSFLOW_PORT/) do
      Crysflow::Config.from_env(base_env({"CRYSFLOW_PORT" => "nope"}), dotenv_path: nil)
    end
    expect_raises(Crysflow::Config::Error, /CRYSFLOW_PORT/) do
      Crysflow::Config.from_env(base_env({"CRYSFLOW_PORT" => "70000"}), dotenv_path: nil)
    end
    expect_raises(Crysflow::Config::Error, /CRYSFLOW_STORE/) do
      Crysflow::Config.from_env(base_env({"CRYSFLOW_STORE" => "mysql"}), dotenv_path: nil)
    end
    expect_raises(Crysflow::Config::Error, /CRYSFLOW_ALLOW_CODE_EXECUTION/) do
      Crysflow::Config.from_env(base_env({"CRYSFLOW_ALLOW_CODE_EXECUTION" => "yes"}), dotenv_path: nil)
    end
    expect_raises(Crysflow::Config::Error, /32 bytes/) do
      Crysflow::Config.from_env(base_env({"CRYSFLOW_SECRET_KEY" => "short"}), dotenv_path: nil)
    end
  end

  it "requires a secret key outside the test env, allows empty in test" do
    expect_raises(Crysflow::Config::Error, /CRYSFLOW_SECRET_KEY is required/) do
      Crysflow::Config.from_env({"CRYSFLOW_ENV" => "development"}, dotenv_path: nil)
    end
    config = Crysflow::Config.from_env({"CRYSFLOW_ENV" => "test"}, dotenv_path: nil)
    config.secret_key.should eq("")
  end

  it "reads .env values but the real environment wins" do
    path = File.tempname("crysflow-dotenv", ".env")
    begin
      File.write(path, "# comment\nCRYSFLOW_PORT=4000\nCRYSFLOW_HOST=\"127.0.0.1\"\nCRYSFLOW_SECRET_KEY=#{valid_key}\n")
      config = Crysflow::Config.from_env({"CRYSFLOW_PORT" => "5000"}, dotenv_path: path)
      config.port.should eq(5000)
      config.host.should eq("127.0.0.1")
    ensure
      FileUtils.rm(path) if File.exists?(path)
    end
  end
end

private def valid_key : String
  Base64.strict_encode(Bytes.new(32))
end

private def base_env(extra : Hash(String, String)) : Hash(String, String)
  {"CRYSFLOW_SECRET_KEY" => valid_key}.merge(extra)
end
