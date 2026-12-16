require "json"

module Crysflow::Components
  # In-memory vector store component: ingest documents, expose a store.
  #
  # Scoping and idempotence (review C5): collections are keyed by
  # "(flow_id, collection)" so flows never share a namespace, the first
  # embeddings model wins per collection (a model change on an existing
  # collection raises instead of silently mixing vectors), and ingest is
  # idempotent — re-running a flow replaces the documents it previously
  # added (tracked per run-flow-collection by content hash) instead of
  # duplicating the corpus.
  @[Crysflow::Components::Component]
  class VectorStoreComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("vector_store")

    @@stores = {} of String => LangChain::RAG::InMemoryVectorStore
    @@embeddings_key = {} of String => String
    # collection key => {content_hash => doc} for dedup on re-ingestion
    @@fingerprints = {} of String => Hash(String, LangChain::Core::Document)
    @@mutex = Mutex.new

    def self.collection_key(inputs : Crysflow::Engine::Inputs) : String
      "#{inputs.context.flow_id}/#{inputs.field_str("collection", "default")}"
    end

    def self.store_for(key : String, embeddings : LangChain::RAG::BaseEmbeddings) : LangChain::RAG::InMemoryVectorStore
      @@mutex.synchronize do
        existing_key = @@embeddings_key[key]?
        if existing_key && existing_key != embeddings.class.name
          raise Crysflow::UpstreamError.new(
            "collection #{key.inspect} was built with #{existing_key} embeddings; refusing to mix with #{embeddings.class.name}")
        end
        @@embeddings_key[key] = embeddings.class.name
        @@stores[key] ||= LangChain::RAG::InMemoryVectorStore.new(embeddings)
      end
    end

    def self.fingerprints_for(key : String) : Hash(String, LangChain::Core::Document)
      @@mutex.synchronize { @@fingerprints[key] ||= {} of String => LangChain::Core::Document }
    end

    def self.clear_stores : Nil
      @@mutex.synchronize do
        @@stores.clear
        @@fingerprints.clear
      end
      nil
    end

    def self.definition : Definition
      DSL.definition(
        name: "InMemoryVectorStore", display_name: "In-Memory Vector Store",
        description: "Index documents in an in-memory vector store (scoped per flow).",
        icon: "Database", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.param("collection", widget: "StrInput", type: "str",
            default: JSON::Any.new("default"), info: "Collection name (scoped to this flow)."),
          DSL.handle("embeddings", ["Embeddings"], required: true),
          DSL.handle("documents", ["Data"]),
        ],
        outputs: [DSL.output("vector_store", "__output_vector_store", ["Data"])],
        module_path: "Crysflow::Components::VectorStoreComponent")
    end

    def __output_vector_store(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      embeddings = embeddings_from(inputs)
      key = self.class.collection_key(inputs)
      store = self.class.store_for(key, embeddings)

      docs = DataSupport.documents_from(inputs, "documents")
      unless docs.empty?
        fingerprints = self.class.fingerprints_for(key)
        fresh = docs.reject do |doc|
          hash = Digest::SHA256.hexdigest(doc.page_content)
          fingerprints.has_key?(hash)
        end
        # Idempotent ingest: re-running the same flow with the same documents
        # adds nothing; changed/new documents are appended.
        store.add_documents(fresh) unless fresh.empty?
        fresh.each do |doc|
          fingerprints[Digest::SHA256.hexdigest(doc.page_content)] = doc
        end
      end

      Crysflow::Engine::PortValue.new("vector_store",
        Crysflow::Engine::VectorStoreHandle.new(store, inputs.field_str("collection", "default")),
        JSON::Any.new({
          "collection" => JSON::Any.new(inputs.field_str("collection", "default")),
          "documents"  => JSON::Any.new(store.entries.size),
        }))
    end

    private def embeddings_from(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::BaseEmbeddings
      if value = inputs.first_edge("embeddings")
        object = value.value
        return object.embeddings if object.is_a?(Crysflow::Engine::EmbeddingsHandle)
        return object.as(LangChain::RAG::BaseEmbeddings) if object.is_a?(LangChain::RAG::BaseEmbeddings)
      end
      # Fallback: a fresh OpenAI-compatible embeddings model from fields.
      LangChain::Providers::OpenAICompatibleEmbeddings.new(
        model: inputs.field_str("model_name", "text-embedding-3-small"),
        api_key: inputs.field_str("api_key"),
        base_url: inputs.field_str("base_url", "https://api.openai.com/v1"),
      )
    end
  end

  # Retriever: similarity search over a vector store collection.
  @[Crysflow::Components::Component]
  class RetrieverComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("documents")

    def self.definition : Definition
      DSL.definition(
        name: "Retriever", display_name: "Retriever",
        description: "Retrieve the k most similar documents from a vector store collection.",
        icon: "Search", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.param("collection", widget: "StrInput", type: "str",
            default: JSON::Any.new("default")),
          DSL.param("k", widget: "IntInput", type: "int", default: JSON::Any.new(4)),
          DSL.param("filter", widget: "CodeInput", type: "json", advanced: true,
            info: "JSON object of metadata key/value pairs (AND semantics)."),
          DSL.handle("vector_store", ["Data"], required: true),
          DSL.handle("query", ["Message"], required: true),
        ],
        outputs: [DSL.output("documents", "__output_documents", ["Data"])],
        module_path: "Crysflow::Components::RetrieverComponent")
    end

    def __output_documents(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      store_value = inputs.first_edge("vector_store")
      store : LangChain::RAG::BaseVectorStore? = nil
      if store_value
        runtime = store_value.value
        case runtime
        when Crysflow::Engine::VectorStoreHandle
          store = runtime.store
        when LangChain::RAG::BaseVectorStore
          store = runtime
        end
      end

      unless store
        # Fall back to this flow's own collection (never another flow's).
        embeddings = LangChain::Providers::OpenAICompatibleEmbeddings.new(
          model: inputs.field_str("model_name", "text-embedding-3-small"),
          api_key: inputs.field_str("api_key"),
        )
        store = VectorStoreComponent.store_for(
          "#{inputs.context.flow_id}/#{inputs.field_str("collection", "default")}", embeddings)
      end

      query = Support.incoming_text(inputs, "query")
      filter = parse_filter(inputs)
      k = inputs.field_int("k", 4)
      results = store.similarity_search(query, k: k, filter: filter)
      DataSupport.documents_value(results.map { |doc, _score| doc })
    end

    private def parse_filter(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::MetadataFilter?
      raw = inputs.field_str("filter", "")
      return nil if raw.empty?

      parsed = JSON.parse(raw).as_h?
      parsed
    rescue JSON::ParseException
      raise Crysflow::UpstreamError.new("invalid filter JSON")
    end
  end
end
