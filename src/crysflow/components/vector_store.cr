require "json"

module Crysflow::Components
  # In-memory vector store component: ingest documents, expose a store.
  @[Crysflow::Components::Component]
  class VectorStoreComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("vector_store")

    @@stores = {} of String => LangChain::RAG::InMemoryVectorStore

    def self.store_for(key : String, embeddings : LangChain::RAG::BaseEmbeddings) : LangChain::RAG::InMemoryVectorStore
      @@stores[key] ||= LangChain::RAG::InMemoryVectorStore.new(embeddings)
    end

    def self.clear_stores : Nil
      @@stores.clear
      nil
    end

    def self.definition : Definition
      DSL.definition(
        name: "InMemoryVectorStore", display_name: "In-Memory Vector Store",
        description: "Index documents in an in-memory vector store.",
        icon: "Database", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.param("collection", widget: "StrInput", type: "str",
            default: JSON::Any.new("default"), info: "Collection name within this server."),
          DSL.handle("embeddings", ["Embeddings"], required: true),
          DSL.handle("documents", ["Data"]),
        ],
        outputs: [DSL.output("vector_store", "__output_vector_store", ["Data"])],
        module_path: "Crysflow::Components::VectorStoreComponent")
    end

    def __output_vector_store(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      embeddings = embeddings_from(inputs)
      store = self.class.store_for(inputs.field_str("collection", "default"), embeddings)
      docs = DataSupport.documents_from(inputs, "documents")
      store.add_documents(docs) unless docs.empty?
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
        # Fall back to the named collection (same one the store component
        # wrote to), resolving its embeddings model from the fields.
        embeddings = LangChain::Providers::OpenAICompatibleEmbeddings.new(
          model: inputs.field_str("model_name", "text-embedding-3-small"),
          api_key: inputs.field_str("api_key"),
        )
        store = VectorStoreComponent.store_for(inputs.field_str("collection", "default"), embeddings)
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
