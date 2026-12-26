# nido

a small coding agent for the terminal, written in [Roc](https://www.roc-lang.org) and talking to models through [llama.cpp](https://github.com/ggml-org/llama.cpp) or OpenCode Zen and OpenCode Go over their OpenAI-compatible APIs.

_nido_ is Italian for nest, where new things hatch.

```text
nido · llama.cpp · qwen4-35b
~/code/blog

Type a message, or /help for commands.

› the tests fail, can you fix them?

▸ run pnpm test
◌ allow? [y] yes · [n] no · [a] always (this session) a
▸ running pnpm test
│ FAIL  src/slug.test.ts > slugify > joins every word
│ expected 'hello-big world' to be 'hello-big-world'
│ Tests  1 failed | 2 passed (3)
│ exit code 1

▸ reading src/slug.ts  4 lines
▸ edit src/slug.ts:2
│ -   return title.toLowerCase().replace(" ", "-")
│ +   return title.toLowerCase().replaceAll(" ", "-")
◌ allow? [y] yes · [n] no · [a] always (this session) y
edited

▸ running pnpm test
│ Tests  3 passed (3)

`replace` only changed the first space. `replaceAll` changes every one, and all 3 tests pass now.

└─ 3.1k in · 168 out · 112.4 tok/s · 4s · ctx █░░░░░░░░░ 2% of 131.1k
```

## start

You need Roc 0.1.0 and either a running `llama-server` or an OpenCode Zen/Go API key in `.env`.

```sh
roc build src/main.roc --output=dist/nido
cd your/project
path/to/nido/dist/nido
```

On first start nido asks for the provider (`llama.cpp`, `OpenCode Zen` or `OpenCode Go`), the server URL for `llama.cpp`, and a required OpenCode API key, then writes `nido.conf` and `.env`. Type `/help` for commands; `/provider` switches provider and model without restarting.

## how it is built

A nest of rings: the inner ones are pure, the outer ones touch the terminal and the disk.

```text
╭─ main.roc ─────────────────────────────────────╮
│   cli/  the terminal    adapters/  the system  │
│ ╭─ config/ ──────────────────────────────────╮ │
│ │   nido.conf as types                       │ │
│ │ ╭─ agent/ ───────────────────────────────╮ │ │
│ │ │   the loop · the tools · the session   │ │ │
│ │ │ ╭─ llm/ ─────────────────────────────╮ │ │ │
│ │ │ │   chat · models · sse · transport  │ │ │ │
│ │ │ ╰────────────────────────────────────╯ │ │ │
│ │ ╰────────────────────────────────────────╯ │ │
│ ╰────────────────────────────────────────────╯ │
╰────────────────────────────────────────────────╯
  each ring sees only the rings inside it
```

- [what nido does](docs/behavior.md)
- [how it is built, and why](docs/architecture.md)
- [what is missing](docs/roadmap.md)
- [Roc 0.1.0 notes](docs/roc-0.1.md)
- [the end-to-end benchmark](bench/README.md)

## license

MIT
