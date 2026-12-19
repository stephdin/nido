# nido

A small coding agent for the terminal, written in [Roc](https://www.roc-lang.org). It runs on local models through [llama.cpp](https://github.com/ggml-org/llama.cpp).

*Nido* is Italian for nest, where new things hatch.

## Getting started

You need Roc 0.1.0 and a running `llama-server`.

```sh
roc build src/main.roc --output=dist/nido
cd your/project
path/to/nido/dist/nido
```

On first start nido asks for the server URL and writes `nido.conf`. Type `/help` for commands.

## Features

| Feature | Status |
|---|---|
| Streamed answers and reasoning | done |
| Tools: `read_file`, `list_dir`, `write_file`, `edit_file`, `run_command` | done |
| Model picker, loading and waiting for the server | done |
| `/setup` and `nido.conf` | done |
| Approval before a change (yes, no with a reason, always this session) | done |
| Permissions per tool (`/tools`: allow, ask, deny) | done |
| Search tool | planned |
| Project instructions from `AGENTS.md` | planned |
| Context management | planned |
| Saved and resumable sessions | planned |

## License

MIT
