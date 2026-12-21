<p align="center">
  <img src="frontend/public/logo.svg" alt="CrysFlow logo" width="112" height="112">
</p>

<h1 align="center">CrysFlow</h1>

<p align="center"><strong>LangFlow, crystallized.</strong></p>

<p align="center">
  Visual flow builder for <a href="../langchain.cr"><code>langchain.cr</code></a> — design, run and<br />
  share LLM pipelines built with the Crystal LangChain shard, from a graphical<br />
  canvas instead of code alone.
</p>

<img src="frontend/public/og-image.png" alt="CrysFlow — LangFlow, crystallized. Visual flow builder for langchain.cr: LCEL chains, agents, RAG, tools and MCP." width="100%" />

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
