require "json"
require "openssl"

module Crysflow
  # Encrypted-at-rest secrets (ADR-0003): AES-256-CBC + HMAC-SHA256
  # (encrypt-then-MAC). The stdlib OpenSSL binding (Crystal 1.18) exposes
  # no AEAD auth-tag API, hence CBC + HMAC with independently derived keys:
  # HKDF-SHA256(master, info="crysflow/enc") and HKDF-SHA256(master,
  # info="crysflow/mac"), each expanded to 32 bytes. Ciphertext format is
  # strictly "v1:<iv_b64>:<tag_b64>:<ct_b64>"; anything else is rejected
  # (no silent plaintext downgrade).
  module Secrets
    HKDF_INFO_ENC = "crysflow/enc"
    HKDF_INFO_MAC = "crysflow/mac"

    def self.master_key : Bytes
      raw = Server.config.secret_key
      bytes = decode_key(raw)
      unless bytes && bytes.size == 32
        raise Crysflow::Error.new(500, "CRYSFLOW_SECRET_KEY must decode to 32 bytes (base64 or hex)")
      end
      bytes.not_nil!
    end

    def self.decode_key(raw : String) : Bytes?
      return nil if raw.empty?

      begin
        decoded = Base64.decode(raw)
        return decoded if decoded.size == 32
      rescue
      end
      return nil unless raw.size.even? && raw.matches?(/\A[0-9a-fA-F]+\z/)

      bytes = Bytes.new(raw.size // 2)
      raw_bytes = raw.to_slice
      i = 0
      while i < raw_bytes.size
        bytes[i // 2] = (nibble(raw_bytes[i]) << 4) | nibble(raw_bytes[i + 1])
        i += 2
      end
      bytes
    end

    # HKDF-SHA256 (RFC 5869): PRK = HMAC(salt=0^32, IKM); OKM = expand(PRK, info).
    def self.hkdf(ikm : Bytes, info : String, length : Int32 = 32) : Bytes
      salt = Bytes.new(32)
      prk = hmac_with_key(salt, ikm)
      okm = Bytes.empty
      block = Bytes.empty
      counter = 1_u8
      while okm.size < length
        block = hmac_with_key(prk, block + info.to_slice + Bytes[counter])
        okm += block
        counter += 1
      end
      okm[0, length]
    end

    private def self.encryption_key : Bytes
      hkdf(master_key, HKDF_INFO_ENC)
    end

    private def self.mac_key : Bytes
      hkdf(master_key, HKDF_INFO_MAC)
    end

    def self.encrypt(plaintext : String) : String
      return plaintext if plaintext.empty?

      cipher = OpenSSL::Cipher.new("aes-256-cbc")
      cipher.encrypt
      cipher.key = encryption_key
      iv = cipher.random_iv
      cipher.iv = iv
      ciphertext = cipher.update(plaintext) + cipher.final
      tag = hmac(iv + ciphertext)

      "v1:#{Base64.strict_encode(iv)}:#{Base64.strict_encode(tag)}:#{Base64.strict_encode(ciphertext)}"
    end

    # Strict: only the v1 envelope is accepted. Legacy/plain values raise
    # so a downgraded or corrupted row can never be silently trusted.
    def self.decrypt(stored : String) : String
      unless stored.starts_with?("v1:")
        raise Crysflow::Error.new(500, "stored secret has an unsupported format (expected v1 envelope)")
      end

      parts = stored.split(":", 4)
      unless parts.size == 4
        raise Crysflow::Error.new(500, "stored secret envelope is malformed")
      end

      _v, iv_b64, tag_b64, ct_b64 = parts
      begin
        iv = Base64.decode(iv_b64)
        tag = Base64.decode(tag_b64)
        ciphertext = Base64.decode(ct_b64)
      rescue ex : ArgumentError
        raise Crysflow::Error.new(500, "stored secret envelope is not valid base64: #{ex.message}")
      end

      expected = hmac(iv + ciphertext)
      unless expected.size == tag.size && secure_equal?(expected, tag)
        raise Crysflow::Error.new(500, "stored secret failed authentication")
      end

      decipher = OpenSSL::Cipher.new("aes-256-cbc")
      decipher.decrypt
      decipher.key = encryption_key
      decipher.iv = iv
      String.new(decipher.update(ciphertext) + decipher.final)
    rescue ex : OpenSSL::Error
      raise Crysflow::Error.new(500, "cannot decrypt stored secret: #{ex.message}")
    end

    def self.encrypted?(stored : String) : Bool
      stored.starts_with?("v1:")
    end

    private def self.hmac(data : Bytes) : Bytes
      hmac_with_key(mac_key, data)
    end

    private def self.hmac_with_key(key : Bytes, data : Bytes) : Bytes
      OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, key, data)
    end

    private def self.secure_equal?(a : Bytes, b : Bytes) : Bool
      return false unless a.size == b.size

      diff = 0_u8
      a.each_with_index { |byte, i| diff |= byte ^ b[i] }
      diff == 0
    end

    private def self.nibble(byte : UInt8) : UInt8
      case byte
      when 48..57 then (byte - 48).to_u8
      when 65..70 then (byte - 55).to_u8
      else             (byte - 87).to_u8
      end
    end
  end

  # Global variables backed by the database (encrypted values), falling
  # back to environment variables. §10 of the plan.
  module GlobalVariables
    def self.set(db : ::DB::Database, name : String, value : String, secret : Bool = true) : Nil
      stored = secret ? Secrets.encrypt(value) : value
      now = Time.utc.to_rfc3339
      is_secret = secret ? 1 : 0
      # Single upsert statement (ON CONFLICT on the UNIQUE name): no
      # check-then-write race between concurrent first-time sets.
      db.exec("INSERT INTO global_variables (id, name, value, is_secret, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(name) DO UPDATE SET value = excluded.value, is_secret = excluded.is_secret, updated_at = excluded.updated_at",
        UUID.random.to_s, name, stored, is_secret, now, now)
      Server.global_variables[name] = value
      nil
    end

    def self.delete(db : ::DB::Database, name : String) : Bool
      existed = db.exec("DELETE FROM global_variables WHERE name = ?", name).rows_affected > 0
      Server.global_variables.delete(name)
      existed
    end

    # Names a flow actually needs: every `global_variable` referenced by its
    # fields (plus explicitly requested extras). This is the ONLY set ever
    # resolved into a run context — never the whole process environment.
    def self.required_names(flow : Flow::Flow, extra : Iterable(String) = [] of String) : Set(String)
      names = Set(String).new
      extra.each { |n| names.add(n) }
      flow.graph.nodes.each do |node|
        node.fields.each_value do |field|
          if var = field.global_variable
            names.add(var)
          end
        end
      end
      names
    end

    # Scoped snapshot for one run: resolves ONLY `names` (DB → server view →
    # process env, in that precedence per name). DB rows win over env.
    def self.snapshot_for(db : ::DB::Database, names : Iterable(String)) : Hash(String, String)
      result = {} of String => String
      names.each do |name|
        if value = resolve(db, name)
          result[name] = value
        end
      end
      result
    end

    # Back-compat snapshot without an explicit name set: resolves MRU server
    # variables only (never dumps ENV). Prefer snapshot_for with flow names.
    def self.snapshot(db : ::DB::Database) : Hash(String, String)
      snapshot_for(db, Server.global_variables.keys)
    end

    def self.load_into_server(db : ::DB::Database) : Nil
      rows = db.query_all("SELECT name, value, is_secret FROM global_variables", as: {String, String, Int32})
      rows.each do |(name, stored, is_secret)|
        begin
          Server.global_variables[name] = is_secret == 1 ? Secrets.decrypt(stored) : stored
        rescue ex : Crysflow::Error
          STDERR.puts "crysflow: cannot decrypt global variable #{name.inspect}: #{ex.message}"
        end
      end
      nil
    end

    # DB values win over environment values of the same name — but only for
    # names that are NOT sensitive infrastructure keys. Provider/model keys
    # (anything a flow legitimately references) resolve normally; internal
    # control variables never do.
    SENSITIVE_PREFIXES = %w[CRYSFLOW_]

    def self.resolve(db : ::DB::Database, name : String) : String?
      row = db.query_one?("SELECT value, is_secret FROM global_variables WHERE name = ?", name, as: {String, Int32})
      if row
        stored, is_secret = row
        return is_secret == 1 ? Secrets.decrypt(stored) : stored
      end
      if value = Server.global_variables[name]?
        return value
      end
      return nil if SENSITIVE_PREFIXES.any? { |prefix| name.starts_with?(prefix) }

      ENV[name]?
    end
  end
end
