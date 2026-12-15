require "../spec_helper"

# Fake embeddings for component specs (deterministic vectors).
class FakeEmbeddings < LangChain::RAG::BaseEmbeddings
  def embed_documents(texts : Array(String)) : Array(Array(Float64))
    texts.map { |t| [t.size.to_f64, 1.0, 0.5] }
  end

  def embed_query(text : String) : Array(Float64)
    embed_documents([text]).first
  end
end

# Minimal fake chat model for component specs (no network).
class FakeChatModel < LangChain::Core::BaseChatModel
  def initialize(@reply : String = "fake reply")
  end

  def invoke(input : LangChain::Core::PromptValue, config : LangChain::Core::RunnableConfig? = nil) : LangChain::Core::AIMessage
    LangChain::Core::AIMessage.new(@reply,
      usage: LangChain::Core::TokenUsage.new(prompt_tokens: 3, completion_tokens: 2, total_tokens: 5))
  end

  def stream(messages : Array(LangChain::Core::Message), config : LangChain::Core::RunnableConfig? = nil, &block : LangChain::Core::AIMessageChunk ->) : LangChain::Core::AIMessage
    @reply.chars.each_slice(2) do |chunk|
      block.call(LangChain::Core::AIMessageChunk.new(chunk.join))
    end
    LangChain::Core::AIMessage.new(@reply,
      usage: LangChain::Core::TokenUsage.new(prompt_tokens: 3, completion_tokens: 2, total_tokens: 5))
  end

  def bind_tools(tools : Array(LangChain::Core::Tool), tool_choice : LangChain::Core::ToolChoice? = nil) : LangChain::Core::BaseChatModel
    self
  end
end

# Shared observation point for stub components (execution counts, received values).
class StubRecorder
  property counts = Hash(String, Int32).new(0)
  property received = [] of JSON::Any

  def bump(label : String) : Nil
    counts[label] += 1
  end

  def count(label : String) : Int32
    counts[label]
  end
end

class StubSourceComponent < Crysflow::Engine::Component
  def initialize(@recorder : StubRecorder? = nil)
  end

  def definition : JSON::Any
    JSON::Any.new({"name" => JSON::Any.new("StubSource")})
  end

  def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    @recorder.try(&.bump("source"))
    Crysflow::Engine::PortValue.new("Message", JSON::Any.new(inputs.field_str("text", "hello")))
  end
end

class StubTransformComponent < Crysflow::Engine::Component
  def initialize(@recorder : StubRecorder? = nil)
  end

  def definition : JSON::Any
    JSON::Any.new({"name" => JSON::Any.new("StubTransform")})
  end

  def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    @recorder.try(&.bump("transform"))
    incoming = inputs.first_edge("input_value")
    text = ""
    if incoming
      text = case value = incoming.value
             when JSON::Any                then value.as_s? || ""
             when LangChain::Core::Message then value.content
             else                               ""
             end
    end
    text = inputs.field_str("input_value", "") if text.empty?
    result = inputs.field_str("prefix") + text + inputs.field_str("suffix")
    Crysflow::Engine::PortValue.new("Message", JSON::Any.new(result))
  end
end

class StubSinkComponent < Crysflow::Engine::Component
  def initialize(@recorder : StubRecorder? = nil)
  end

  def definition : JSON::Any
    JSON::Any.new({"name" => JSON::Any.new("StubSink")})
  end

  def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    @recorder.try(&.bump("sink"))
    values = inputs.edge_values("input_value")
    result = values.empty? ? JSON::Any.new(inputs.field_str("input_value", "")) : values.first.to_json_value
    if recorder = @recorder
      values.each { |pv| recorder.received << pv.to_json_value }
      recorder.received << result if values.empty?
    end
    Crysflow::Engine::PortValue.new("Message", result)
  end
end

class StubTokenComponent < Crysflow::Engine::Component
  def definition : JSON::Any
    JSON::Any.new({"name" => JSON::Any.new("StubToken")})
  end

  def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    sink.call(JSON::Any.new({"delta" => JSON::Any.new("Hel")}))
    sink.call(JSON::Any.new({"delta" => JSON::Any.new("lo")}))
    Crysflow::Engine::PortValue.new("Message", JSON::Any.new("Hello"))
  end
end

class StubFailingComponent < Crysflow::Engine::Component
  def definition : JSON::Any
    JSON::Any.new({"name" => JSON::Any.new("StubFailing")})
  end

  def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    raise "boom"
  end
end

class StubSlowComponent < Crysflow::Engine::Component
  def initialize(@recorder : StubRecorder? = nil)
  end

  def definition : JSON::Any
    JSON::Any.new({"name" => JSON::Any.new("StubSlow")})
  end

  def execute(inputs : Crysflow::Engine::Inputs, output : String, sink : Proc(JSON::Any, Nil)) : Crysflow::Engine::PortValue
    @recorder.try(&.bump("slow"))
    deadline = Time.monotonic + inputs.field_int("sleep_ms", 200).milliseconds
    while Time.monotonic < deadline
      raise Crysflow::Engine::CancelledError.new if inputs.context.cancelled?

      sleep 5.milliseconds
    end
    Crysflow::Engine::PortValue.new("Message", JSON::Any.new("slow"))
  end
end

def stub_registry(recorder : StubRecorder? = nil) : Crysflow::Engine::Registry
  {
    "StubSource"    => -> { StubSourceComponent.new(recorder).as(Crysflow::Engine::Component) },
    "StubTransform" => -> { StubTransformComponent.new(recorder).as(Crysflow::Engine::Component) },
    "StubSink"      => -> { StubSinkComponent.new(recorder).as(Crysflow::Engine::Component) },
    "StubToken"     => -> { StubTokenComponent.new.as(Crysflow::Engine::Component) },
    "StubFailing"   => -> { StubFailingComponent.new.as(Crysflow::Engine::Component) },
    "StubSlow"      => -> { StubSlowComponent.new(recorder).as(Crysflow::Engine::Component) },
  }
end

def ex_field(
  name : String,
  type : String = "str",
  value : JSON::Any? = nil,
  required : Bool = false,
  input_types : Array(String)? = nil,
  list : Bool = false,
) : Crysflow::Flow::Field
  Crysflow::Flow::Field.new(
    name: name, type: type, value: value, required: required,
    input_types: input_types, list: list)
end

def ex_output(name : String = "out", types : Array(String) = ["Message"]) : Crysflow::Flow::Output
  Crysflow::Flow::Output.new(name: name, types: types)
end

def ex_node(
  id : String,
  type : String,
  fields : Array(Crysflow::Flow::Field) = [] of Crysflow::Flow::Field,
  outputs : Array(Crysflow::Flow::Output) = [] of Crysflow::Flow::Output,
) : Crysflow::Flow::Node
  Crysflow::Flow::Node.new(
    id: id, type: type, display_name: type,
    fields: fields.index_by(&.name), field_order: fields.map(&.name), outputs: outputs)
end

def ex_edge(source : String, target : String, field_name : String = "input_value",
            source_name : String = "out", types : Array(String) = ["Message"]) : Crysflow::Flow::Edge
  Crysflow::Flow::Edge.new(
    source: source, target: target,
    source_handle: Crysflow::Flow::Handle.new(source, source_name, types, "Stub"),
    target_handle: Crysflow::Flow::Handle.new(target, field_name, types, "other"))
end

def ex_flow(
  nodes : Array(Crysflow::Flow::Node),
  edges : Array(Crysflow::Flow::Edge) = [] of Crysflow::Flow::Edge,
  name : String = "test-flow",
) : Crysflow::Flow::Flow
  Crysflow::Flow::Flow.new(name: name,
    graph: Crysflow::Flow::Graph.new(nodes: nodes, edges: edges))
end
