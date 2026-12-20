# nido

a small coding agent for the terminal, written in [Roc](https://www.roc-lang.org) and running local models through [llama.cpp](https://github.com/ggml-org/llama.cpp).

_nido_ is Italian for nest, where new things hatch.

```text
nido · qwen4-35b
~/code/storefront

Type a message, or /help for commands.

› remember dark mode after a page reload

› reading src/theme.ts  19 lines
› edit src/theme.ts:14
  -   document.documentElement.dataset.theme = theme
  +   document.documentElement.dataset.theme = theme
  +   localStorage.setItem("theme", theme)
allow? y yes · n no · a always (this session) y
  edited

› run  pnpm test
allow? y yes · n no · a always (this session) y
  Test Files  1 passed (1)
  Tests       3 passed (3)
  Duration    412ms

Dark mode now persists across reloads, and the theme tests pass.

  2.6k in · 214 out · 112.4 tok/s · 3s · context 2% of 131.1k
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
- [how it is built](docs/architecture.md)
- [the roadmap](docs/roadmap.md)
- [Roc 0.1.0 notes](docs/roc-0.1.md)

## license

MIT
