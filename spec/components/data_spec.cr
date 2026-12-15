require "../spec_helper"
require "../support/stub_components"
require "file_utils"

private def data_inputs(
  fields : Hash(String, JSON::Any) = {} of String => JSON::Any,
  edges : Hash(String, Array(Crysflow::Engine::PortValue)) = {} of String => Array(Crysflow::Engine::PortValue),
) : Crysflow::Engine::Inputs
  Crysflow::Engine::Inputs.new(Crysflow::Engine::RunContext.new(flow_id: "f"),
    fields: fields, edges: edges)
end

private def doc_value(content : String, metadata : Hash(String, JSON::Any) = {} of String => JSON::Any) : Crysflow::Engine::PortValue
  Crysflow::Engine::PortValue.new("Data",
    JSON::Any.new({"page_content" => JSON::Any.new(content), "metadata" => JSON::Any.new(metadata)}))
end

describe "text splitter components" do
  it "splits with the recursive splitter" do
    Crysflow::Components::Registry.boot!
    component = Crysflow::Components::Registry.factory("RecursiveTextSplitter").not_nil!.call
    inputs = data_inputs(
      fields: {
        "chunk_size"     => JSON::Any.new(30),
        "chunk_overlap"  => JSON::Any.new(0),
        "keep_separator" => JSON::Any.new(false),
      },
      edges: {"input_value" => [doc_value("one two three four five six seven eight nine ten")]},
    )
    value = component.execute(inputs, "chunks", ->(_j : JSON::Any) { })
    chunks = value.to_json_value.as_a
    chunks.size.should be >= 2
    chunks.all? { |c| c["page_content"].as_s.size <= 31 }.should be_true
  end

  it "splits on the character separator" do
    component = Crysflow::Components::CharacterTextSplitterComponent.new
    inputs = data_inputs(
      fields: {
        "separator"     => JSON::Any.new("\n\n"),
        "chunk_size"    => JSON::Any.new(20),
        "chunk_overlap" => JSON::Any.new(0),
      },
      edges: {"input_value" => [doc_value("First paragraph.\n\nSecond paragraph here.\n\nThird.")]},
    )
    value = component.execute(inputs, "chunks", ->(_j : JSON::Any) { })
    contents = value.to_json_value.as_a.map { |c| c["page_content"].as_s }
    contents.size.should eq(3)
    contents[0].should eq("First paragraph.")
  end
end

describe "loader components" do
  before_all do
    FileUtils.mkdir_p(Crysflow::Server.files_root)
    File.write(Crysflow::Server.flows_files_path("note.txt"), "hello from file")
    File.write(Crysflow::Server.flows_files_path("data.csv"), "name,city\nRaj,Paris\nAda,London\n")
  end

  it "loads a text file as a document" do
    component = Crysflow::Components::FileLoaderComponent.new
    inputs = data_inputs(edges: {"input_value" => [
      Crysflow::Engine::PortValue.new("Message", JSON::Any.new("note.txt")),
    ]})
    value = component.execute(inputs, "data", ->(_j : JSON::Any) { })
    value.to_json_value.as_a[0]["page_content"].as_s.should eq("hello from file")
  end

  it "loads one document per CSV row" do
    component = Crysflow::Components::CsvLoaderComponent.new
    inputs = data_inputs(edges: {"input_value" => [
      Crysflow::Engine::PortValue.new("Message", JSON::Any.new("data.csv")),
    ]})
    value = component.execute(inputs, "data", ->(_j : JSON::Any) { })
    rows = value.to_json_value.as_a
    rows.size.should eq(2)
    rows[0]["page_content"].as_s.should contain("Raj")
    rows[1]["page_content"].as_s.should contain("London")
  end

  it "errors clearly on a missing file" do
    component = Crysflow::Components::FileLoaderComponent.new
    inputs = data_inputs(edges: {"input_value" => [
      Crysflow::Engine::PortValue.new("Message", JSON::Any.new("nope.txt")),
    ]})
    expect_raises(Crysflow::UpstreamError, /cannot read file/) do
      component.execute(inputs, "data", ->(_j : JSON::Any) { })
    end
  end

  it "errors clearly when pdftotext is missing or fails" do
    component = Crysflow::Components::PdfLoaderComponent.new
    File.write(Crysflow::Server.flows_files_path("x.pdf"), "%PDF-fake")
    inputs = data_inputs(edges: {"input_value" => [
      Crysflow::Engine::PortValue.new("Message", JSON::Any.new("x.pdf")),
    ]})
    begin
      component.execute(inputs, "data", ->(_j : JSON::Any) { })
      fail "expected an UpstreamError"
    rescue Crysflow::UpstreamError
      # either missing binary or failed extraction on the fake PDF
    end
  end
end

describe "vector store + retriever components" do
  it "indexes documents and retrieves the closest ones" do
    Crysflow::Components::Registry.boot!
    Crysflow::Components::VectorStoreComponent.clear_stores

    store_component = Crysflow::Components::Registry.factory("InMemoryVectorStore").not_nil!.call
    fake_embeddings = FakeEmbeddings.new.as(LangChain::RAG::BaseEmbeddings)

    store_inputs = data_inputs(
      fields: {
        "collection" => JSON::Any.new("spec-collection"),
      },
      edges: {
        "documents" => [
          doc_value("the cat sits", {"kind" => JSON::Any.new("animal")}),
          doc_value("rocket launch", {"kind" => JSON::Any.new("space")}),
        ],
        "embeddings" => [Crysflow::Engine::PortValue.new("Embeddings",
          Crysflow::Engine::EmbeddingsHandle.new(fake_embeddings))],
      },
    )
    result = store_component.execute(store_inputs, "vector_store", ->(_j : JSON::Any) { })
    result.to_json_value["documents"].as_i.should eq(2)
    result.value.as(Crysflow::Engine::VectorStoreHandle).store.should_not be_nil

    retriever = Crysflow::Components::Registry.factory("Retriever").not_nil!.call
    query_inputs = data_inputs(
      fields: {
        "collection" => JSON::Any.new("spec-collection"),
        "k"          => JSON::Any.new(1),
      },
      edges: {
        "vector_store" => [result],
        "query"        => [Crysflow::Engine::PortValue.new("Message", JSON::Any.new("the cat sits"))],
      },
    )
    found = retriever.execute(query_inputs, "documents", ->(_j : JSON::Any) { })
    found.to_json_value.as_a.size.should eq(1)
    found.to_json_value.as_a[0]["page_content"].as_s.should eq("the cat sits")
  end
end
