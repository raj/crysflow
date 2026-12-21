# Compatibility matrix (generated)

| Langflow area | CrysFlow component | langchain.cr capability |
|---|---|---|
| Agents | Agent | ToolCallingAgent (ReAct) |
| Data | CSVLoader | Splitters, InMemoryVectorStore, retriever |
| Data | CharacterTextSplitter | Splitters, InMemoryVectorStore, retriever |
| Data | DirectoryLoader | Splitters, InMemoryVectorStore, retriever |
| Data | FileLoader | Splitters, InMemoryVectorStore, retriever |
| Data | InMemoryVectorStore | Splitters, InMemoryVectorStore, retriever |
| Data | MarkdownTextSplitter | Splitters, InMemoryVectorStore, retriever |
| Data | PDFLoader | Splitters, InMemoryVectorStore, retriever |
| Data | RecursiveTextSplitter | Splitters, InMemoryVectorStore, retriever |
| Data | Retriever | Splitters, InMemoryVectorStore, retriever |
| Data | URLLoader | Splitters, InMemoryVectorStore, retriever |
| Embeddings | Embeddings | OpenAI/Ollama/compatible embeddings |
| Flow Utilities | ConditionalRouter | Core contracts (Messages, Runnable, parsers) |
| Flow Utilities | Delay | Core contracts (Messages, Runnable, parsers) |
| Flow Utilities | Loop | Core contracts (Messages, Runnable, parsers) |
| Flow Utilities | Merge | Core contracts (Messages, Runnable, parsers) |
| Inputs & Outputs | ChatInput | Core contracts (Messages, Runnable, parsers) |
| Inputs & Outputs | ChatOutput | Core contracts (Messages, Runnable, parsers) |
| Inputs & Outputs | TextInput | Core contracts (Messages, Runnable, parsers) |
| Inputs & Outputs | TextOutput | Core contracts (Messages, Runnable, parsers) |
| Inputs & Outputs | WebhookInput | Core contracts (Messages, Runnable, parsers) |
| Memory | ChatMemory | Core contracts (Messages, Runnable, parsers) |
| Models | AnthropicModel | OpenAI/Anthropic/Ollama/OpenAI-compatible providers |
| Models | EchoLLM | OpenAI/Anthropic/Ollama/OpenAI-compatible providers |
| Models | OllamaModel | OpenAI/Anthropic/Ollama/OpenAI-compatible providers |
| Models | OpenAICompatibleModel | OpenAI/Anthropic/Ollama/OpenAI-compatible providers |
| Models | OpenAIModel | OpenAI/Anthropic/Ollama/OpenAI-compatible providers |
| Output Parsers | JsonOutputParser | JSON sanitizer, StructuredOutputRunnable |
| Output Parsers | StringOutputParser | JSON sanitizer, StructuredOutputRunnable |
| Output Parsers | StructuredOutput | JSON sanitizer, StructuredOutputRunnable |
| Output Parsers | TypeConvert | JSON sanitizer, StructuredOutputRunnable |
| Prompts | FewShotPrompt | PromptTemplate/ChatPromptTemplate |
| Prompts | PromptTemplate | PromptTemplate/ChatPromptTemplate |
| Tools | APIRequest | TypedTool/ToolRegistry, MCP client |
| Tools | Calculator | TypedTool/ToolRegistry, MCP client |
| Tools | FileTools | TypedTool/ToolRegistry, MCP client |
| Tools | MCPTools | TypedTool/ToolRegistry, MCP client |

Generated from the live registry (37 components).
