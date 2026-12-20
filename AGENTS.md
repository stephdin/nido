# AGENTS.md

Notes for coding agents working in this repo.

**nido** is a lightweight coding agent for the terminal, written in **Roc 0.1.0** (the Zig rewrite) on the **basic-cli 0.29.0** platform. It talks to a local **llama.cpp** server through its OpenAI-compatible API. The name is Italian for "nest", the nest of the mythical Roc bird.

Work only inside this repository. Don't read other projects or folders next to it. The one exception is the basic-cli source in Roc's package cache (see [docs/roc-0.1.md](docs/roc-0.1.md)).

## Map

```
main.roc — reads config, plugs ports, starts the REPL
   │
   ├── cli/        drives the core: Repl · Start · Setup · Picker · Approve · Input · Read
   │               prints events: View · ChatView · ToolView · Ansi
   │
   ├── agent/      the core: Agent · Session · Server · Prompt · Tools · Tool · tools/*
   │     │
   │     └── llm/  Chat · Models · Llm · Sse · Transport
   │
   ├── config/     KeyValue · Config (reads and writes nido.conf; uses Tools defaults)
   │
   └── adapters/   HttpTransport · Files · Shell · Clock · ConfigFile
                   (implement the ports the core defines)
```

```
src/
  main.roc              composition root: load the config, plug the adapters into the ports, start the REPL
  llm/                  a tiny AI-SDK-like library; pure, all I/O through the Transport port
    Transport.roc       the port: Request, Response, Streamed, Client
    Sse.roc             streamed bytes into `data:` events
    Chat.roc            the chat request, decoding events, joining deltas into a Reply
    Models.roc          /models and /models/load: requests and parsing
    Llm.roc             the API: stream!, list_models!, load_model! and their errors
  agent/                what makes nido an agent: the loop and its tools; pure, effects through ports
    Agent.roc           the tool loop: Ports, Turn, Ending, run!
    Session.roc         the API for user interfaces: Ports, Settings, Conversation, ask!, AskEvent
    Server.roc          connect!, select! (load and wait), WaitEvent
    Prompt.roc          the system prompt, from system.md (embedded)
    Tools.roc           all tools, Permissions, Action, the Files and Shell ports, prepare!, perform!
    Tool.roc            what every tool is and shares: Spec, Permission, the path argument and its rules
    tools/              the tools, one pure module each: tool, parse, result, note
      ReadFile.roc
      ListDir.roc
      WriteFile.roc     plus Write and prepare (the file as read, its line endings)
      EditFile.roc      plus Edit and prepare (the edit applied to the file as read)
      RunCommand.roc    plus Outcome and timeout_ms
  config/               nido.conf as text; pure
    KeyValue.roc        the line format: parse, get, set
    Config.roc          nido.conf as types: Display, Setup, Settings, Save (the port), Error, parse, with_*
    default.conf        the template written on first start (embedded)
  adapters/             effects only: each exports its finished port, built with basic-cli
    HttpTransport.roc   client: a Transport.Client for a URL
    Files.roc           port: Tools.Files
    Shell.roc           detect!: Tools.Shell for the shell found
    Clock.roc           port: Session.Clock
    ConfigFile.roc      load! and save: Config.Save
  cli/                  driving side: the terminal interface
    Repl.roc            the `› ` loop and its commands
    Start.roc           start-up: connect, preferred model or picker, load
    Setup.roc           /setup (and the first start) and /tools
    Picker.roc          the model picker
    Approve.roc         Session.Ports.approve!: the preview and `allow?`
    Input.roc           what the user typed: server_url, choice, answer, command; pure
    Read.roc            one line after a prompt; a Ctrl+C is acknowledged here
    View.roc            text around the chat: start-up, picker, commands, errors; pure
    ChatView.roc        text while the model answers: the stream and the usage line; pure
    ToolView.roc        text for tool calls, previews and command output; pure
    Ansi.roc            escape codes
```

Dependencies point inward: `cli/` → `agent/` → `llm/`; `config/` → `agent/` (for `Tools.all` and `Tools.Permissions`); `adapters/` → port types in `agent/` and `llm/`, and `config/`; only `main.roc` sees everything.

## Rules

- **Pure core.** `llm/`, `agent/` and `config/` never import `pf.*`. Effects go through ports (records of `!` functions) and stay tiny; logic lives in pure functions.
- **Ports.** A port is a record of `!` functions declared by the inner module that owns the effect (`Transport.Client` in `llm/`, `Tools.Files` and `Session.Clock` in `agent/`, `Config.Save` in `config/`); its adapter lives in `adapters/` and exports it finished (`Files.port`), so `main.roc` only plugs them in. The app's ports live in `Session.Ports` as one field each; `Config.Save` is passed beside it.
- **Boundaries.** Only `main.roc` imports `adapters/`. `cli/` talks to the core only through `Session` and `Server` (plus `llm/` and `agent/` types for display), and never decides anything: progress comes as `Session.AskEvent` / `Server.WaitEvent`, which `ChatView`, `ToolView` and `View` render.
- **Shape.** Export only what other modules use; tests in the same file can call private helpers. File layout: imports, a short `##` module doc, the exported block, private helpers, then `# Tests` at the end (test helpers included, with `#` comments). `##` documents the definition below it, exported or not, in one or two lines that say what the name doesn't; `#` is a note inside a body. Lines stay within 100 columns; a record with three or more fields goes one field per line (a test fixture may be long).
- **Tests.** Test pure functions with `expect`. An `expect` can't call an effectful function, not even with a fake port.
- **Errors.** Errors are tags (`TransportErr(Str)`, `BadStatus(U16, Str)`, `LoadFailed(Str)`, ...), each carrying what its message needs: the line, the URL, the name. `View.error` is the only place they become text.
- **Strings.** Status lines and prompts are lowercase fragments without a period (`waiting…`, `loading q… 12s`, `setup › `, `allow?`); what happened is a sentence (`Connected to …`, `Tools saved in nido.conf.`). ` · ` separates parts; `…` ends what is still going on and marks what was cut. The user's words (`purpose`, `verb`, `doing`, `note`) and the model's (`definition`, `result`) never mix: a tool result is always a sentence for the model, never empty.
- **Optional.** A value that may be absent is `Try(a, [Reason])`, the tag saying why: `Try(Str, [Unset])`, `Try(U64, [Unknown])`, `Try(Chat.Timings, [NoTimings])`.
- **Ctrl+C.** Each word is a layer. `Interrupted`: a blocking call was cut (`Transport`, `Clock`, `Read.line!`); `Agent.Ending.Interrupted`: the turn ended with what it had. `Stop` / `Stopped`: one tool call was cut (`Approve`, `Tools.perform!`). `Cancelled`: a dialog was left as it was. `Quit`: the program ends. `Failed`: the error was printed; nothing changes. A Ctrl+C is acknowledged (`Signal.poll!()`) right where `Interrupted` is noticed, nowhere else.
- **New tools.** Each gets its own module in `agent/tools/` (`tool : Tool.Spec`, `parse`, `result`, `note`, all pure) and an entry in `Tools.all`; the config key, `/tools`, the definitions and the verbs follow from that. Then a case in `Tools.Action`, a branch each in `Tools.prepare!`, `Tools.perform!` and `Tools.spec` (and `ToolView` for `doing` / `preview`), and its port function in `Tools.Files`. Paths must stay inside the project: no `..`, absolute paths, `~` or drive letters (`Tool.check_path`). Tools that change files also use `Tool.check_writable`.
- **Spacing.** Every printed block (reasoning, answer, a step's tool calls, the usage line, a message like `Tools saved …`, the prompt) starts with one blank line and ends at the start of a line; nothing adds a blank line after itself. Print messages with `View.block(text)`; `View.prompt` brings its own blank line. Lines that belong together stay together (tool calls of one step, a preview and its question, a command and its last lines). A status line (`waiting…`, `loading…`, `checking…`) stands where the next block's first line goes, so whatever replaces it doesn't add another blank line; a turn that ends without text erases the status line and moves up one line (`Ansi.up`).

## Commands

[Task](https://taskfile.dev): `task dev`, `task check`, `task test`, `task fmt`, `task build` (to `dist/nido.exe`), `task start`, `task clean`. Pass arguments after `--`.

## Design decisions

- **A CLI, not a TUI.** Append-only output styled with ANSI codes. No redrawing, panes or TUI library; the only cursor moves are replacing the status line and, when it goes unused, moving up one line.
- **Everything by hand.** No SDK: nido does the tool loop, SSE parsing and joining of streamed tool calls itself.
- **Keep the core pure.** Request building, response decoding, the tool loop's decisions and all printed text are pure and tested.
- **Use basic-cli.** Build a custom platform only if basic-cli lacks something concrete (e.g. sandboxing).
- **Local models, small to large.** Prompts and tool descriptions are short imperative lines, one rule each, so small models (tried on the development machine) cope. The real target is bigger models on a separate machine over the network, so don't rule out a feature only because tiny models can't handle it.
- **llama.cpp only, for now.** Other local engines (vLLM, Ollama, LM Studio, ...) may come later: a plain OpenAI-compatible baseline in `llm/` (optional `status`, `stream_options.include_usage`, both reasoning field names, an optional API key), with llama.cpp's extras (loading, progress, timings, context size) as an optional engine layer.
- **Not planned:** MCP, subagents, skills. Each is a project of its own; the core agent comes first.

## Reference

- [docs/behavior.md](docs/behavior.md) — what nido does, string by string: start-up, setup, picker, turns, approval, commands, slash commands, configuration. Read it before changing user-facing behavior.
- [docs/architecture.md](docs/architecture.md) — the shape of the code, its vocabulary and its voice. Read it before adding a module, a type or a message.
- [docs/llama-cpp.md](docs/llama-cpp.md) — the llama.cpp server API nido depends on.
- [docs/roadmap.md](docs/roadmap.md) — what's planned and open questions.
- [docs/roc-0.1.md](docs/roc-0.1.md) — environment, basic-cli 0.29.0 APIs, verified Roc 0.1.0 syntax.
- [plans/tools.md](plans/tools.md) — the tool plan.
