require "./spec_helper"

describe Crysflow::DB do
  it "maps dialect types" do
    Crysflow::DB.uuid_type(Crysflow::Config::Store::Postgres).should eq("UUID")
    Crysflow::DB.uuid_type(Crysflow::Config::Store::Sqlite).should eq("TEXT")
    Crysflow::DB.json_type(Crysflow::Config::Store::Postgres).should eq("JSONB")
    Crysflow::DB.json_type(Crysflow::Config::Store::Sqlite).should eq("TEXT")
    Crysflow::DB.bool_type(Crysflow::Config::Store::Postgres).should eq("BOOLEAN")
    Crysflow::DB.bool_type(Crysflow::Config::Store::Sqlite).should eq("INTEGER")
    Crysflow::DB.ts_type(Crysflow::Config::Store::Postgres).should eq("TIMESTAMPTZ")
    Crysflow::DB.ts_type(Crysflow::Config::Store::Sqlite).should eq("TEXT")
  end

  it "migrates SQLite (in-memory) idempotently and creates every table" do
    db = connect_sqlite_memory
    Crysflow::DB.migrate!(db, Crysflow::Config::Store::Sqlite)
    Crysflow::DB.migrate!(db, Crysflow::Config::Store::Sqlite)

    tables = db.query_all(
      "SELECT name FROM sqlite_master WHERE type='table'", as: String
    ).to_set
    %w[users folders flows flow_versions api_keys global_variables
      runs vertex_logs files chat_sessions schema_migrations].each do |table|
      tables.includes?(table).should be_true
    end

    versions = db.query_all("SELECT version FROM schema_migrations", as: String)
    versions.should eq(["0001"])

    columns = db.query_all("SELECT name FROM pragma_table_info('flows')", as: String)
    columns.includes?("data").should be_true
    columns.includes?("endpoint_name").should be_true
  end

  it "migrates PostgreSQL when CRYSFLOW_TEST_DATABASE_URL is set" do
    url = ENV["CRYSFLOW_TEST_DATABASE_URL"]?
    if url.nil? || url.empty?
      puts "(skipped: CRYSFLOW_TEST_DATABASE_URL not set)"
      next
    end

    db = Crysflow::DB.connect(Crysflow::Config::Store::Postgres, url)
    Crysflow::DB.migrate!(db, Crysflow::Config::Store::Postgres)
    Crysflow::DB.migrate!(db, Crysflow::Config::Store::Postgres)

    versions = db.query_all("SELECT version FROM schema_migrations", as: String)
    versions.should eq(["0001"])
  end
end

private def connect_sqlite_memory : DB::Database
  Crysflow::DB.connect(Crysflow::Config::Store::Sqlite, ":memory:")
end
