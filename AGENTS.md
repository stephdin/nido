# AGENTS.md

Notes for coding agents working in this repo.

**nido** is a lightweight coding agent for the terminal, written in **Roc 0.1.0** (the Zig rewrite) on the **basic-cli 0.29.0** platform. It talks to a local **llama.cpp** server through its OpenAI-compatible API. The name is Italian for "nest", the nest of the mythical Roc bird.

Work only inside this repository. Don't read other projects or folders next to it. The one exception is the basic-cli source in Roc's package cache (see [docs/roc-0.1.md](docs/roc-0.1.md)).

## Read first

- [docs/architecture.md](docs/architecture.md): the rings, the modules, ports, the words, the voice, Ctrl+C, a module's shape, adding a tool, the decisions. Its rules hold for every change.
- [docs/behavior.md](docs/behavior.md): what nido does, string by string. Read it before changing what the user sees, and change it with the code.
- [docs/roc-0.1.md](docs/roc-0.1.md): verified Roc 0.1.0 syntax and basic-cli APIs. Most Roc found online is older syntax.

## Commands

[Task](https://taskfile.dev): `task dev`, `task check` (type-check, then `task lint`), `task test`, `task fmt`, `task build` (to `dist/nido.exe`), `task transcript` (a quick dev build, then compare what nido prints with a recording; see [bench/README.md](bench/README.md)), `task start`, `task clean`. Pass arguments after `--`.

For quick effectful or throwaway checks, run `roc src/main.roc` directly (or a throwaway app in `src/`) instead of rebuilding the binary with `task build`, which takes a couple of minutes.

A change is done when `task fmt`, `task check` and `task test` pass, new pure logic has its `expect`s, and the docs say what the code does.

## Reference

- [docs/llama-cpp.md](docs/llama-cpp.md): the llama.cpp server API nido depends on.
- [docs/features.md](docs/features.md): what nido can do, and what is still missing or planned.
