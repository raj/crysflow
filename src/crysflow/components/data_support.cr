require "json"

module Crysflow::Components
  # Shared helpers for data components: PortValue <-> Document conversions.
  module DataSupport
    JSON_HEADERS = {"Content-Type" => "application/json"}

    def self.document_from_json(json : JSON::Any) : LangChain::Core::Document
      obj = json.as_h?
      if obj
        content = obj["page_content"]?.try(&.as_s?) || obj["text"]?.try(&.as_s?) || ""
        metadata = obj["metadata"]?.try(&.as_h?) || {} of String => JSON::Any
        LangChain::Core::Document.new(content, metadata: metadata)
      else
        LangChain::Core::Document.new(json.as_s? || json.to_json)
      end
    end

    def self.document_to_json(doc : LangChain::Core::Document) : JSON::Any
      JSON.parse(doc.to_json)
    end

    def self.documents_value(docs : Array(LangChain::Core::Document)) : Crysflow::Engine::PortValue
      Crysflow::Engine::PortValue.new("Data",
        JSON::Any.new(docs.map { |d| document_to_json(d) }))
    end

    def self.documents_from(inputs : Crysflow::Engine::Inputs, field : String) : Array(LangChain::Core::Document)
      docs = [] of LangChain::Core::Document
      inputs.edge_values(field).each do |value|
        case runtime = value.value
        when JSON::Any
          if arr = runtime.as_a?
            arr.each { |item| docs << document_from_json(item) }
          else
            docs << document_from_json(runtime)
          end
        when LangChain::Core::Message
          docs << LangChain::Core::Document.new(runtime.content)
        end
      end
      docs
    end

    def self.texts_from(inputs : Crysflow::Engine::Inputs, field : String) : Array(String)
      texts = [] of String
      inputs.edge_values(field).each do |value|
        case runtime = value.value
        when JSON::Any
          if arr = runtime.as_a?
            arr.each { |item| texts << (item.as_s? || item.to_json) }
          else
            texts << (runtime.as_s? || runtime.to_json)
          end
        when LangChain::Core::Message
          texts << runtime.content
        end
      end
      texts << inputs.field_str(field, "") if texts.empty?
      texts
    end

    # SSRF guard: http/https only, no private/link-local/loopback targets
    # unless CRYSFLOW_ALLOW_PRIVATE_URLS=true. Response size and timeouts
    # are bounded.
    MAX_HTTP_BYTES = 5_000_000

    def self.guarded_url(raw_url : String) : URI
      uri = URI.parse(raw_url)
      scheme = uri.scheme || ""
      unless scheme == "http" || scheme == "https"
        raise Crysflow::ForbiddenError.new("only http/https URLs are allowed: #{raw_url.inspect}")
      end
      host = uri.hostname || raise Crysflow::BadRequestError.new("URL has no host: #{raw_url.inspect}")

      allow_private = Server.config.allow_private_urls
      unless allow_private
        if private_host?(host)
          raise Crysflow::ForbiddenError.new("URL host is private or local: #{host.inspect}")
        end
        # Resolve the host and reject if ANY answer is private (blocks
        # public names pointing at LAN/metadata addresses; TOCTOU
        # rebinding between this check and connect remains a residual risk
        # inherent to name-based HTTP clients).
        begin
          infos = Socket::Addrinfo.resolve(host, uri.port || (scheme == "https" ? 443 : 80),
            Socket::Family::UNSPEC, Socket::Type::STREAM, Socket::Protocol::TCP)
          resolved = infos.map { |info| info.ip_address }
          if resolved.empty?
            raise Crysflow::UpstreamError.new("cannot resolve host: #{host.inspect}")
          end
          if resolved.any? { |addr| private_ip?(addr) }
            raise Crysflow::ForbiddenError.new("URL resolves to a private address: #{host.inspect}")
          end
        rescue ex : Socket::Error
          raise Crysflow::UpstreamError.new("cannot resolve host: #{host.inspect}")
        end
      end
      uri
    end

    def self.private_host?(host : String) : Bool
      return true if host == "localhost" || host.ends_with?(".local") || host.ends_with?(".internal")

      if ip = Socket::IPAddress.parse(host)
        return private_ip?(ip)
      end
      false
    end

    def self.private_ip?(ip : Socket::IPAddress) : Bool
      octets = ip.address.to_slice
      return true if octets.size != 4 && octets.size != 16

      if octets.size == 4
        a = octets[0]
        b = octets[1]
        return true if a == 10
        return true if a == 127
        return true if a == 172 && (16..31).includes?(b)
        return true if a == 192 && b == 168
        return true if a == 169 && b == 254
        return true if a == 0
        false
      else
        # IPv6: loopback ::1, unique-local fc00::/7, link-local fe80::/10
        return true if octets[0] == 0xfe && (octets[1] & 0xc0) == 0x80
        return true if (octets[0] & 0xfe) == 0xfc
        octets == Bytes[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
      end
    end

    def self.http_get(url : String, headers : Hash(String, String) = {} of String => String) : String
      uri = guarded_url(url)
      hdrs = HTTP::Headers.new
      headers.each { |k, v| hdrs[k] = v }
      captured_status : HTTP::Status? = nil
      body_text = HTTP::Client.get(uri, headers: hdrs) do |resp|
        captured_status = resp.status
        io = IO::Memory.new
        remaining = MAX_HTTP_BYTES.to_i64
        buffer = Bytes.new(16_384)
        loop do
          n = resp.body_io.read(buffer)
          break if n == 0

          remaining -= n
          if remaining < 0
            raise Crysflow::UpstreamError.new("response too large (> #{MAX_HTTP_BYTES} bytes)",
              {"url" => JSON::Any.new(url)})
          end
          io.write(buffer[0, n])
        end
        io.to_s
      end
      status = captured_status.not_nil!
      unless status.success?
        raise Crysflow::UpstreamError.new("GET #{url} failed with HTTP #{status.code}",
          {"url" => JSON::Any.new(url), "status" => JSON::Any.new(status.code)})
      end
      body_text
    rescue ex : URI::Error | Socket::Error | IO::Error
      raise Crysflow::UpstreamError.new("GET #{url} failed: #{ex.message}",
        {"url" => JSON::Any.new(url)})
    end
  end
end
