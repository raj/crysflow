require "json"
require "openssl"

module Crysflow
  # Encrypted-at-rest secrets (ADR-0003): AES-256-CBC + HMAC-SHA256
  # (encrypt-then-MAC) with a 32-byte master key from CRYSFLOW_SECRET_KEY.
  # The stdlib OpenSSL binding (Crystal 1.18) exposes no GCM auth-tag API,
  # hence CBC+HMAC. Ciphertext format: "v1:<iv_b64>:<tag_b64>:<ct_b64>".
  module Secrets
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

    def self.encryption_key : Bytes
      master_key[0, 16]
    end

    def self.mac_key : Bytes
      master_key[16, 16]
    end

    def self.encrypt(plaintext : String) : String
      return plaintext if plaintext.empty?

      cipher = OpenSSL::Cipher.new("aes-256-cbc")
      cipher.encrypt
      cipher.key = master_key
      iv = cipher.random_iv
      cipher.iv = iv
      ciphertext = cipher.update(plaintext) + cipher.final
      tag = hmac(iv + ciphertext)

      "v1:#{Base64.strict_encode(iv)}:#{Base64.strict_encode(tag)}:#{Base64.strict_encode(ciphertext)}"
    end

    def self.decrypt(stored : String) : String
      return stored unless stored.starts_with?("v1:")

      parts = stored.split(":", 4)
      return stored unless parts.size == 4

      _v, iv_b64, tag_b64, ct_b64 = parts
      iv = Base64.decode(iv_b64)
      tag = Base64.decode(tag_b64)
      ciphertext = Base64.decode(ct_b64)

      expected = hmac(iv + ciphertext)
      unless expected.size == tag.size && secure_equal?(expected, tag)
        raise Crysflow::Error.new(500, "stored secret failed authentication")
      end

      decipher = OpenSSL::Cipher.new("aes-256-cbc")
      decipher.decrypt
      decipher.key = master_key
      decipher.iv = iv
      String.new(decipher.update(ciphertext) + decipher.final)
    rescue ex : OpenSSL::Error
      raise Crysflow::Error.new(500, "cannot decrypt stored secret: #{ex.message}")
    end

    def self.encrypted?(stored : String) : Bool
      stored.starts_with?("v1:")
    end

    private def self.hmac(data : Bytes) : Bytes
      digest = OpenSSL::Digest.new("SHA256")
      digest.update(mac_key)
      digest.update(data)
      digest.final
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
      existing = db.query_one?("SELECT id FROM global_variables WHERE name = ?", name, as: String)
      now = Time.utc.to_rfc3339
      if existing
        db.exec("UPDATE global_variables SET value = ?, is_secret = ?, updated_at = ? WHERE name = ?",
          stored, secret ? 1 : 0, now, name)
      else
        db.exec("INSERT INTO global_variables (id, name, value, is_secret, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
          UUID.random.to_s, name, stored, secret ? 1 : 0, now, now)
      end
      Server.global_variables[name] = value
      nil
    end

    def self.delete(db : ::DB::Database, name : String) : Bool
      existed = db.exec("DELETE FROM global_variables WHERE name = ?", name).rows_affected > 0
      Server.global_variables.delete(name)
      existed
    end

    # Snapshot for one run: DB rows (decrypted) merged under the live
    # server view, then process env as fallback. Returns a fresh hash so
    # concurrent runs never observe each other's mutations.
    def self.snapshot(db : ::DB::Database) : Hash(String, String)
      result = {} of String => String
      ENV.each { |k, v| result[k] = v }
      begin
        rows = db.query_all("SELECT name, value, is_secret FROM global_variables", as: {String, String, Int32})
        rows.each do |(name, stored, is_secret)|
          begin
            result[name] = is_secret == 1 ? Secrets.decrypt(stored) : stored
          rescue Crysflow::Error
            # leave env value in place
          end
        end
      rescue Exception
        # DB unavailable: env + memory only
      end
      Server.global_variables.each { |k, v| result[k] = v }
      result
    end

    def self.load_into_server(db : ::DB::Database) : Nil
      rows = db.query_all("SELECT name, value, is_secret FROM global_variables", as: {String, String, Int32})
      rows.each do |(name, stored, is_secret)|
        begin
          Server.global_variables[name] = is_secret == 1 ? Secrets.decrypt(stored) : stored
        rescue Crysflow::Error
          # Master key unavailable: leave the variable unresolved (env may still provide it).
        end
      end
      nil
    end

    # DB values win over environment values of the same name.
    def self.resolve(db : ::DB::Database, name : String) : String?
      if value = Server.global_variables[name]?
        return value
      end
      row = db.query_one?("SELECT value, is_secret FROM global_variables WHERE name = ?", name, as: {String, Int32})
      if row
        stored, is_secret = row
        return is_secret == 1 ? Secrets.decrypt(stored) : stored
      end
      ENV[name]?
    end
  end
end
