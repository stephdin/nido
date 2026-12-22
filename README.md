# nido

a small coding agent for the terminal, written in [Roc](https://www.roc-lang.org) and running local models through [llama.cpp](https://github.com/ggml-org/llama.cpp).

_nido_ is Italian for nest, where new things hatch.

```text
nido · qwen4-35b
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
- [features and what's still planned](docs/features.md)
- [how it is built](docs/architecture.md)
- [Roc 0.1.0 notes](docs/roc-0.1.md)
- [the end-to-end benchmark](bench/README.md)

## license

MIT
