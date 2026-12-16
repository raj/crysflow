require "json"
require "openssl"
require "openssl/hmac"
require "uuid"

module Crysflow
  # User accounts and signed sessions (§10 P1+P2).
  #
  # Passwords: PBKDF2-HMAC-SHA256 (210k iterations, random 16-byte salt),
  # stored as "pbkdf2$<iterations>$<salt_b64>$<hash_b64>".
  # Sessions: stateless HMAC-signed tokens in an HttpOnly cookie:
  # "<user_id>.<expiry_unix>.<hmac_b64>" — no server-side session table.
  module Auth
    ITERATIONS     = 210_000
    SESSION_COOKIE = "crysflow_session"
    SESSION_TTL    = 7.days

    record User, id : String, username : String, is_superuser : Bool

    def self.hash_password(password : String) : String
      salt = Random::Secure.random_bytes(16)
      hash = pbkdf2(password, salt, ITERATIONS)
      "pbkdf2$#{ITERATIONS}$#{Base64.strict_encode(salt)}$#{Base64.strict_encode(hash)}"
    end

    def self.verify_password(password : String, stored : String) : Bool
      parts = stored.split("$")
      return false unless parts.size == 4 && parts[0] == "pbkdf2"

      iterations = parts[1].to_i? || return false
      salt = Base64.decode(parts[2])
      expected = Base64.decode(parts[3])
      actual = pbkdf2(password, salt, iterations)
      secure_equal?(actual, expected)
    rescue ArgumentError
      false
    end

    private def self.pbkdf2(password : String, salt : Bytes, iterations : Int32) : Bytes
      # PBKDF2 with a single 32-byte block (RFC 2898, dkLen = hLen = 32).
      # NOTE: the accumulator needs an explicit byte copy — `Bytes#dup`
      # shares the underlying buffer in Crystal, which would alias U and T.
      u = hmac(password.to_slice, salt + Bytes[0_u8, 0_u8, 0_u8, 1_u8])
      acc = Bytes.new(u.size)
      u.each_with_index { |b, i| acc[i] = b }
      (iterations - 1).times do
        u = hmac(password.to_slice, u)
        acc.each_with_index { |b, i| acc[i] = b ^ u[i] }
      end
      acc
    end

    private def self.hmac(key : Bytes, data : Bytes) : Bytes
      OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, key, data)
    end

    private def self.secure_equal?(a : Bytes, b : Bytes) : Bool
      return false unless a.size == b.size

      diff = 0_u8
      a.each_with_index { |byte, i| diff |= byte ^ b[i] }
      diff == 0
    end

    # --- user store -------------------------------------------------------

    def self.create_user(db : ::DB::Database, username : String, password : String, is_superuser : Bool = false) : User
      if username.empty?
        raise Crysflow::BadRequestError.new("username is required")
      end
      if password.size < 8
        raise Crysflow::BadRequestError.new("password must be at least 8 characters")
      end

      id = UUID.random.to_s
      now = Time.utc.to_rfc3339
      begin
        db.exec("INSERT INTO users (id, username, password_hash, is_superuser, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
          id, username, hash_password(password), is_superuser ? bool_true(db) : bool_false(db), now, now)
      rescue ex
        # SQLite3::Exception inherits ::Exception (not DB::Error), so match
        # on the message: concurrent or duplicate creation is a conflict.
        if ex.message.try(&.includes?("UNIQUE constraint"))
          raise Crysflow::ConflictError.new("username #{username.inspect} is taken")
        end
        raise ex
      end
      User.new(id, username, is_superuser)
    end

    def self.authenticate(db : ::DB::Database, username : String, password : String) : User?
      row = db.query_one?("SELECT id, password_hash, is_superuser FROM users WHERE username = ?",
        username, as: {String, String, Int64})
      return nil unless row

      id, stored, flag = row
      # Constant-ish work for unknown users: run a throwaway PBKDF2 to keep
      # login latency flat and block user enumeration by timing.
      known = verify_password(password, stored)
      unless known
        pbkdf2(password, "timing".to_slice, ITERATIONS)
        return nil
      end

      User.new(id, username, truthy?(flag))
    end

    def self.list_users(db : ::DB::Database) : Array(User)
      rows = db.query_all("SELECT id, username, is_superuser FROM users ORDER BY username",
        as: {String, String, Int64})
      rows.map { |(id, username, flag)| User.new(id, username, truthy?(flag)) }
    end

    def self.get_user(db : ::DB::Database, id : String) : User?
      row = db.query_one?("SELECT username, is_superuser FROM users WHERE id = ?", id,
        as: {String, Int64})
      return nil unless row

      User.new(id, row[0], truthy?(row[1]))
    end

    def self.delete_user(db : ::DB::Database, id : String) : Bool
      db.exec("DELETE FROM users WHERE id = ?", id).rows_affected > 0
    end

    def self.set_password(db : ::DB::Database, id : String, password : String) : Bool
      return false if password.size < 8

      # Changing a password bumps updated_at; sessions carry the user id
      # only, so existing sessions stay valid — but API-key-bound sessions
      # and the signed-cookie expiry still bound exposure. (Full server-side
      # revocation would need a per-user token_version; tracked as future work.)
      db.exec("UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?",
        hash_password(password), Time.utc.to_rfc3339, id).rows_affected > 0
    end

    def self.set_superuser(db : ::DB::Database, id : String, value : Bool) : Bool
      db.exec("UPDATE users SET is_superuser = ?, updated_at = ? WHERE id = ?",
        value ? bool_true(db) : bool_false(db), Time.utc.to_rfc3339, id).rows_affected > 0
    end

    private def self.truthy?(value : Int64) : Bool
      value != 0
    end

    private def self.bool_true(db : ::DB::Database) : Int32 | Bool
      Server.config.store.postgres? ? true : 1
    end

    private def self.bool_false(db : ::DB::Database) : Int32 | Bool
      Server.config.store.postgres? ? false : 0
    end

    # --- bootstrap ---------------------------------------------------------

    # Creates the superuser from CRYSFLOW_SUPERUSER[_PASSWORD] when no users
    # exist yet. No-op when env vars are missing (local dev without auth).
    def self.bootstrap_superuser(db : ::DB::Database) : Nil
      username = ENV["CRYSFLOW_SUPERUSER"]?
      password = ENV["CRYSFLOW_SUPERUSER_PASSWORD"]?
      return unless username && !username.empty? && password && !password.empty?

      count = db.query_one("SELECT COUNT(*) FROM users", as: Int32)
      return if count > 0

      create_user(db, username, password, is_superuser: true)
      STDERR.puts "crysflow: superuser #{username.inspect} bootstrapped"
      nil
    rescue ex
      STDERR.puts "crysflow: superuser bootstrap failed: #{ex.message}"
      nil
    end

    # --- sessions ------------------------------------------------------------

    def self.session_token(user_id : String) : String
      expiry = (Time.utc + SESSION_TTL).to_unix
      payload = "#{user_id}.#{expiry}"
      "#{payload}.#{Base64.strict_encode(hmac(Secrets.master_key, payload.to_slice))}"
    end

    def self.user_from_token(token : String) : String?
      parts = token.split(".")
      return nil unless parts.size == 3

      user_id, expiry_text, signature_b64 = parts
      expiry = expiry_text.to_i64? || return nil
      return nil if Time.utc.to_unix > expiry

      expected = Base64.strict_encode(hmac(Secrets.master_key, "#{user_id}.#{expiry_text}".to_slice))
      return nil unless secure_equal?(expected.to_slice, signature_b64.to_slice)

      user_id
    rescue ArgumentError
      nil
    end

    def self.current_user(env : HTTP::Server::Context) : User?
      token = env.request.cookies[SESSION_COOKIE]?.try(&.value) || ""
      return nil if token.empty?

      user_id = user_from_token(token) || return nil
      get_user(Server.database, user_id)
    rescue
      nil
    end

    def self.set_session_cookie(env : HTTP::Server::Context, user_id : String) : Nil
      cookie = HTTP::Cookie.new(
        name: SESSION_COOKIE,
        value: session_token(user_id),
        path: "/",
        http_only: true,
        secure: Server.config.env == "production",
        samesite: HTTP::Cookie::SameSite::Lax,
        max_age: SESSION_TTL,
      )
      env.response.headers.add("Set-Cookie", cookie.to_s)
      nil
    end

    def self.clear_session_cookie(env : HTTP::Server::Context) : Nil
      cookie = HTTP::Cookie.new(
        name: SESSION_COOKIE, value: "", path: "/", http_only: true,
        max_age: 0.seconds)
      env.response.headers.add("Set-Cookie", cookie.to_s)
      nil
    end

    # Gate for authenticated surfaces: passes when auth is not required,
    # or a valid session exists, or a valid API key is presented.
    def self.require_auth!(env : HTTP::Server::Context) : Nil
      return unless ApiKeys.auth_required?

      return if current_user(env)

      key = env.request.headers["x-api-key"]? || env.request.headers["X-Api-Key"]? || ""
      return if ApiKeys.valid_for?(Server.database, key, "*")

      raise Crysflow::UnauthorizedError.new("authentication required")
    end

    # Admin gate: superuser session or a global API key.
    def self.require_admin!(env : HTTP::Server::Context) : Nil
      return unless ApiKeys.auth_required?

      if user = current_user(env)
        return if user.is_superuser

        raise Crysflow::ForbiddenError.new("superuser required")
      end

      key = env.request.headers["x-api-key"]? || env.request.headers["X-Api-Key"]? || ""
      return if ApiKeys.valid_global?(Server.database, key)

      raise Crysflow::UnauthorizedError.new("invalid or missing credentials")
    end
  end
end
