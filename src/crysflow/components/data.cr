require "json"
require "csv"

module Crysflow::Components
  # Character / Recursive / Markdown text splitters (lib-backed).
  abstract class TextSplitterComponentBase < Base
    Crysflow::Components.outputs_handler("chunks")

    def self.splitter_params : Array(Param)
      [
        DSL.param("chunk_size", widget: "IntInput", type: "int",
          default: JSON::Any.new(1000), info: "Maximum chunk size in characters."),
        DSL.param("chunk_overlap", widget: "IntInput", type: "int",
          default: JSON::Any.new(200), info: "Overlap between consecutive chunks."),
        DSL.handle("input_value", ["Message", "Data"], required: true),
      ]
    end

    def __output_chunks(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      splitter = build_splitter(inputs)
      docs = [] of LangChain::Core::Document
      DataSupport.documents_from(inputs, "input_value").each do |doc|
        splitter.split_text(doc.page_content).each do |chunk|
          docs << LangChain::Core::Document.new(chunk, metadata: doc.metadata.dup)
        end
      end
      DataSupport.documents_value(docs)
    end

    abstract def build_splitter(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::TextSplitter
  end

  @[Crysflow::Components::Component]
  class CharacterTextSplitterComponent < TextSplitterComponentBase
    Crysflow::Components.register_component

    def self.definition : Definition
      DSL.definition(
        name: "CharacterTextSplitter", display_name: "Character Text Splitter",
        description: "Split text on a single fixed separator.",
        icon: "Scissors", category: "Data",
        base_classes: ["Data"],
        params: splitter_params + [
          DSL.param("separator", widget: "StrInput", type: "str",
            default: JSON::Any.new("\n\n"), advanced: true),
        ],
        outputs: [DSL.output("chunks", "__output_chunks", ["Data"])],
        module_path: "Crysflow::Components::CharacterTextSplitterComponent")
    end

    def build_splitter(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::TextSplitter
      LangChain::RAG::CharacterTextSplitter.new(
        separator: inputs.field_str("separator", "\n\n"),
        chunk_size: inputs.field_int("chunk_size", 1000),
        chunk_overlap: inputs.field_int("chunk_overlap", 200))
    end
  end

  @[Crysflow::Components::Component]
  class RecursiveTextSplitterComponent < TextSplitterComponentBase
    Crysflow::Components.register_component

    def self.definition : Definition
      DSL.definition(
        name: "RecursiveTextSplitter", display_name: "Recursive Text Splitter",
        description: "Recursively split text with a separator hierarchy.",
        icon: "Scissors", category: "Data",
        base_classes: ["Data"],
        params: splitter_params + [
          DSL.param("separators", widget: "CodeInput", type: "json",
            default: JSON::Any.new(%(["\\n\\n", "\\n", " ", ""])), advanced: true,
            info: "JSON array of separator strings."),
          DSL.param("keep_separator", widget: "BoolInput", type: "bool",
            default: JSON::Any.new(true), advanced: true),
        ],
        outputs: [DSL.output("chunks", "__output_chunks", ["Data"])],
        module_path: "Crysflow::Components::RecursiveTextSplitterComponent")
    end

    def build_splitter(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::TextSplitter
      separators = inputs.fields["separators"]?.try do |v|
        (v.as_a? || [] of JSON::Any).map { |e| e.as_s? || e.to_json }
      end
      LangChain::RAG::RecursiveCharacterTextSplitter.new(
        chunk_size: inputs.field_int("chunk_size", 1000),
        chunk_overlap: inputs.field_int("chunk_overlap", 200),
        separators: separators && !separators.empty? ? separators : ["\n\n", "\n", " ", ""],
        keep_separator: inputs.fields["keep_separator"]?.try(&.as_bool?) || true)
    end
  end

  @[Crysflow::Components::Component]
  class MarkdownTextSplitterComponent < TextSplitterComponentBase
    Crysflow::Components.register_component

    def self.definition : Definition
      DSL.definition(
        name: "MarkdownTextSplitter", display_name: "Markdown Text Splitter",
        description: "Split Markdown keeping headings and code blocks whole.",
        icon: "Scissors", category: "Data",
        base_classes: ["Data"],
        params: splitter_params,
        outputs: [DSL.output("chunks", "__output_chunks", ["Data"])],
        module_path: "Crysflow::Components::MarkdownTextSplitterComponent")
    end

    def build_splitter(inputs : Crysflow::Engine::Inputs) : LangChain::RAG::TextSplitter
      LangChain::RAG::MarkdownTextSplitter.new(
        chunk_size: inputs.field_int("chunk_size", 1000),
        chunk_overlap: inputs.field_int("chunk_overlap", 200))
    end
  end

  # File loader: read a flow file (txt/md) as one document.
  @[Crysflow::Components::Component]
  class FileLoaderComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "FileLoader", display_name: "File Loader",
        description: "Load a text file (upload) as a document.",
        icon: "FileText", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.handle("input_value", ["Message"], required: true, display_name: "File"),
        ],
        outputs: [DSL.output("data", "__output_data", ["Data"])],
        module_path: "Crysflow::Components::FileLoaderComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      names = DataSupport.texts_from(inputs, "input_value")
      docs = names.map do |name|
        path = Server.flows_files_path(name)
        LangChain::Core::Document.new(
          File.read(path),
          metadata: {"source" => JSON::Any.new(name)})
      rescue ex : File::Error
        raise Crysflow::UpstreamError.new("cannot read file #{name.inspect}: #{ex.message}",
          {"file" => JSON::Any.new(name)})
      end
      DataSupport.documents_value(docs)
    end
  end

  # CSV loader: one document per row.
  @[Crysflow::Components::Component]
  class CsvLoaderComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "CSVLoader", display_name: "CSV Loader",
        description: "Load a CSV file, one document per row.",
        icon: "FileSpreadsheet", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.handle("input_value", ["Message"], required: true, display_name: "File"),
        ],
        outputs: [DSL.output("data", "__output_data", ["Data"])],
        module_path: "Crysflow::Components::CsvLoaderComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      names = DataSupport.texts_from(inputs, "input_value")
      docs = [] of LangChain::Core::Document
      names.each do |name|
        path = Server.flows_files_path(name)
        csv = CSV.new(File.read(path), headers: true)
        i = 0
        csv.each do |row|
          i += 1
          pairs = row.row.to_h.map { |k, val| "#{k}: #{val}" }
          docs << LangChain::Core::Document.new(pairs.join("\n"),
            metadata: {"source" => JSON::Any.new(name), "row" => JSON::Any.new(i - 1)})
        end
      rescue ex : File::Error
        raise Crysflow::UpstreamError.new("cannot read CSV #{name.inspect}: #{ex.message}",
          {"file" => JSON::Any.new(name)})
      end
      DataSupport.documents_value(docs)
    end
  end

  # PDF loader: subprocess adapter (pdftotext when available).
  @[Crysflow::Components::Component]
  class PdfLoaderComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "PDFLoader", display_name: "PDF Loader",
        description: "Extract text from a PDF file (pdftotext adapter).",
        icon: "FileText", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.handle("input_value", ["Message"], required: true, display_name: "File"),
        ],
        outputs: [DSL.output("data", "__output_data", ["Data"])],
        module_path: "Crysflow::Components::PdfLoaderComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      names = DataSupport.texts_from(inputs, "input_value")
      docs = names.map do |name|
        path = Server.flows_files_path(name)
        unless File.exists?(path)
          raise Crysflow::UpstreamError.new("PDF file not found: #{name.inspect}",
            {"file" => JSON::Any.new(name)})
        end
        text = extract_text(path)
        LangChain::Core::Document.new(text, metadata: {"source" => JSON::Any.new(name)})
      end
      DataSupport.documents_value(docs)
    end

    private def extract_text(path : String) : String
      IO::Memory.new.tap do |io|
        status = Process.run("pdftotext", [path, "-"], output: io, error: IO::Memory.new)
        unless status.success?
          raise Crysflow::UpstreamError.new(
            "pdftotext failed (is poppler-utils installed?): #{path}")
        end
      rescue ex : File::NotFoundError
        raise Crysflow::UpstreamError.new(
          "pdftotext not found on PATH; install poppler-utils to load PDFs")
      end.to_s
    end
  end

  # URL loader: fetch a page and strip tags to text.
  @[Crysflow::Components::Component]
  class UrlLoaderComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "URLLoader", display_name: "URL Loader",
        description: "Fetch a URL and load its text content as a document.",
        icon: "Globe", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.param("urls", widget: "MultilineInput", type: "str",
            default: JSON::Any.new(""),
            info: "One URL per line (or a single URL). Alternatively, connect a URL on the URL port."),
          DSL.handle("input_value", ["Message"], display_name: "URL"),
        ],
        outputs: [DSL.output("data", "__output_data", ["Data"])],
        module_path: "Crysflow::Components::UrlLoaderComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      # Field URLs first (one per line), then any URLs arriving on the port.
      urls = inputs.field_str("urls", "").split("\n").map(&.strip).reject(&.empty?)
      urls += DataSupport.texts_from(inputs, "input_value").reject { |u| u.strip.empty? }
      if urls.empty?
        raise Crysflow::UpstreamError.new(
          "URL Loader needs at least one URL: fill the 'urls' field or connect a URL on the URL port",
          {"component" => JSON::Any.new("URLLoader")})
      end
      docs = urls.map do |url|
        html = DataSupport.http_get(url)
        text = html.gsub(/<script.*?<\/script>/m, "").gsub(/<style.*?<\/style>/m, "")
          .gsub(/<[^>]+>/, " ").gsub(/\s+/, " ").strip
        LangChain::Core::Document.new(text, metadata: {"source" => JSON::Any.new(url)})
      end
      DataSupport.documents_value(docs)
    end
  end

  # Directory loader: every file under a directory as documents.
  @[Crysflow::Components::Component]
  class DirectoryLoaderComponent < Base
    Crysflow::Components.register_component
    Crysflow::Components.outputs_handler("data")

    def self.definition : Definition
      DSL.definition(
        name: "DirectoryLoader", display_name: "Directory Loader",
        description: "Load every text file under a directory.",
        icon: "FolderOpen", category: "Data",
        base_classes: ["Data"],
        params: [
          DSL.param("path", widget: "StrInput", type: "str", required: true),
          DSL.param("glob", widget: "StrInput", type: "str",
            default: JSON::Any.new("**/*.{txt,md}"), advanced: true),
        ],
        outputs: [DSL.output("data", "__output_data", ["Data"])],
        module_path: "Crysflow::Components::DirectoryLoaderComponent")
    end

    def __output_data(inputs : Crysflow::Engine::Inputs, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
      requested = inputs.field_str("path")
      pattern = inputs.field_str("glob", "**/*.{txt,md}")

      # Jail: the requested directory must resolve (symlinks included)
      # inside the server's files root (review finding #3).
      root = Server.flows_files_path(requested)
      unless File.directory?(root)
        raise Crysflow::UpstreamError.new("directory not found: #{requested.inspect}",
          {"path" => JSON::Any.new(requested)})
      end
      real_root = File.realpath(root)
      unless real_root.starts_with?(File.realpath(Server.files_root))
        raise Crysflow::ForbiddenError.new("directory is outside the files area: #{requested.inspect}")
      end

      docs = [] of LangChain::Core::Document
      Dir.glob(File.join(real_root, pattern)).each do |path|
        next unless File.file?(path)

        real = File.realpath(path)
        next unless real.starts_with?(real_root)

        begin
          docs << LangChain::Core::Document.new(File.read(real),
            metadata: {"source" => JSON::Any.new(File.basename(real))})
        rescue ex : File::Error
          # skip unreadable entries
        end
      end
      DataSupport.documents_value(docs)
    end
  end
end
