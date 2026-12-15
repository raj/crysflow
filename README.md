# CrysFlow

**LangFlow, crystallized.**

Visual flow builder for [`langchain.cr`](../langchain.cr) — design, run and
share LLM pipelines built with the Crystal LangChain shard, from a graphical
canvas instead of code alone.

## Status

Early scaffold. The flow editor, execution engine and server are yet to be
built on top of `langchain.cr` (LCEL chains, providers, tools, agents, RAG, MCP).
See [TODO.md](TODO.md) for the full LangFlow-parity roadmap.

## Development

```bash
crystal build src/crysflow.cr
```

## License

MIT
