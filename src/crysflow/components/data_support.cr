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

    def self.http_get(url : String, headers : Hash(String, String) = {} of String => String) : String
      hdrs = HTTP::Headers.new
      headers.each { |k, v| hdrs[k] = v }
      response = HTTP::Client.get(url, headers: hdrs)
      unless response.status.success?
        raise Crysflow::UpstreamError.new("GET #{url} failed with HTTP #{response.status_code}",
          {"url" => JSON::Any.new(url), "status" => JSON::Any.new(response.status_code)})
      end
      response.body
    rescue ex : URI::Error | Socket::Error | IO::Error
      raise Crysflow::UpstreamError.new("GET #{url} failed: #{ex.message}",
        {"url" => JSON::Any.new(url)})
    end
  end
end
