# nido

a small coding agent for the terminal, written in [Roc](https://www.roc-lang.org) and running local models through [llama.cpp](https://github.com/ggml-org/llama.cpp).

_nido_ is Italian for nest, where new things hatch.

```text
nido · qwen4-35b
C:\projects\app

Type a message, or /help for commands.

› make the parser handle empty input

› reading src/parser.roc  2 lines
› run  cargo test
allow? y yes · n no · a always (this session) y
  test result: FAILED. 3 passed; 1 failed
  exit code 1

  1.7k in · 262 out · 14.7 tok/s · 8s · context 2% of 32.8k
```

## start

You need Roc 0.1.0 and a running `llama-server`.

```sh
roc build src/main.roc --output=dist/nido
cd your/project
path/to/nido/dist/nido
```

On first start nido asks for the server URL and writes `nido.conf`. Type `/help` for commands.

## more

Streamed answers and reasoning, file and command tools with approval, per-tool permissions, a model picker, `/setup`.

- [what nido does](docs/behavior.md)
- [the roadmap](docs/roadmap.md)
- [Roc 0.1.0 notes](docs/roc-0.1.md)

## license

MIT
