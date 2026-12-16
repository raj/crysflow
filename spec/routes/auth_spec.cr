require "../support/app"

private def with_cookie_header(cookie : String) : HTTP::Headers
  HTTP::Headers{"Cookie" => cookie}
end

private def session_cookie_from(response : HTTP::Client::Response) : String
  header = response.headers["Set-Cookie"]?
  raise "no Set-Cookie header" unless header

  header.split(";").first
end

describe Crysflow::Auth do
  it "hashes passwords with PBKDF2 and verifies them" do
    stored = Crysflow::Auth.hash_password("correct horse battery")
    stored.starts_with?("pbkdf2$210000$").should be_true
    Crysflow::Auth.verify_password("correct horse battery", stored).should be_true
    Crysflow::Auth.verify_password("wrong password", stored).should be_false
    Crysflow::Auth.verify_password("anything", "garbage").should be_false
  end

  it "signs session tokens and rejects tampering/expiry" do
    configure_test_app
    token = Crysflow::Auth.session_token("user-123")
    Crysflow::Auth.user_from_token(token).should eq("user-123")
    Crysflow::Auth.user_from_token(token + "x").should be_nil
    Crysflow::Auth.user_from_token("user-123.1.invalid").should be_nil
    Crysflow::Auth.user_from_token("garbage").should be_nil
  end

  it "creates, authenticates and scopes users" do
    configure_test_app
    db = Crysflow::Server.database
    admin = Crysflow::Auth.create_user(db, "alice", "alice-password", is_superuser: true)
    bob = Crysflow::Auth.create_user(db, "bob", "bob-password-1")

    expect_raises(Crysflow::ConflictError, /taken/) do
      Crysflow::Auth.create_user(db, "alice", "another-password")
    end
    expect_raises(Crysflow::BadRequestError, /at least 8/) do
      Crysflow::Auth.create_user(db, "carol", "short")
    end

    Crysflow::Auth.authenticate(db, "alice", "alice-password").try(&.id).should eq(admin.id)
    Crysflow::Auth.authenticate(db, "alice", "wrong-password").should be_nil
    Crysflow::Auth.authenticate(db, "bob", "bob-password-1").try(&.is_superuser).should be_false

    Crysflow::Auth.list_users(db).map(&.username).should eq(["alice", "bob"])
    Crysflow::Auth.delete_user(db, bob.id).should be_true
    Crysflow::Auth.get_user(db, bob.id).should be_nil
  end
end

describe "auth routes" do
  before_all do
    config = Crysflow::Config.from_env({
      "CRYSFLOW_ENV"                => "test",
      "CRYSFLOW_DATABASE_URL"       => ":memory:",
      "CRYSFLOW_SECRET_KEY"         => Base64.strict_encode(Bytes.new(32, 9_u8)),
      "CRYSFLOW_AUTH_REQUIRED"      => "true",
      "CRYSFLOW_SUPERUSER"          => "root",
      "CRYSFLOW_SUPERUSER_PASSWORD" => "root-password-1",
    }, dotenv_path: nil)
    ENV["CRYSFLOW_SUPERUSER"] = "root"
    ENV["CRYSFLOW_SUPERUSER_PASSWORD"] = "root-password-1"
    Crysflow::Server.configure(config)
    Crysflow::Components::Registry.boot!
  end

  after_all do
    ENV.delete("CRYSFLOW_SUPERUSER")
    ENV.delete("CRYSFLOW_SUPERUSER_PASSWORD")
    configure_test_app
  end

  it "bootstraps the env superuser and logs in with a session cookie" do
    users = json_request("GET", "/api/v1/users")
    users.status.should eq(401) # no credentials yet

    login = call_request_on_app(HTTP::Request.new("POST", "/api/v1/auth/login",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"username":"root","password":"root-password-1"})))
    login.status_code.should eq(200)
    JSON.parse(login.body)["username"].as_s.should eq("root")
    JSON.parse(login.body)["is_superuser"].as_bool?.should be_true

    cookie = session_cookie_from(login)
    me = call_request_on_app(HTTP::Request.new("GET", "/api/v1/auth/me", with_cookie_header(cookie)))
    me.status_code.should eq(200)
    JSON.parse(me.body)["username"].as_s.should eq("root")

    bad = call_request_on_app(HTTP::Request.new("POST", "/api/v1/auth/login",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"username":"root","password":"wrong-password"})))
    bad.status_code.should eq(401)
  end

  it "lets a superuser manage users and rejects non-superusers" do
    login = call_request_on_app(HTTP::Request.new("POST", "/api/v1/auth/login",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"username":"root","password":"root-password-1"})))
    cookie = session_cookie_from(login)

    created = call_request_on_app(HTTP::Request.new("POST", "/api/v1/users",
      with_cookie_header(cookie).tap { |h| h["Content-Type"] = "application/json" },
      %({"username":"dave","password":"dave-password-1"})))
    created.status_code.should eq(201)
    dave_id = JSON.parse(created.body)["id"].as_s

    dave_login = call_request_on_app(HTTP::Request.new("POST", "/api/v1/auth/login",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"username":"dave","password":"dave-password-1"})))
    dave_cookie = session_cookie_from(dave_login)

    denied = call_request_on_app(HTTP::Request.new("GET", "/api/v1/users", with_cookie_header(dave_cookie)))
    denied.status_code.should eq(403)

    deleted = call_request_on_app(HTTP::Request.new("DELETE", "/api/v1/users/#{dave_id}", with_cookie_header(cookie)))
    deleted.status_code.should eq(200)
  end

  it "accepts a logged-in session on gated read endpoints" do
    login = call_request_on_app(HTTP::Request.new("POST", "/api/v1/auth/login",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"username":"root","password":"root-password-1"})))
    cookie = session_cookie_from(login)

    flows = call_request_on_app(HTTP::Request.new("GET", "/api/v1/flows", with_cookie_header(cookie)))
    flows.status_code.should eq(200)

    anon = call_request_on_app(HTTP::Request.new("GET", "/api/v1/flows"))
    anon.status_code.should eq(401)
  end
end
