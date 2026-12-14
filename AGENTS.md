# AGENTS.md

Notes for coding agents working in this repo.

**nido** is a lightweight coding agent for the terminal, written in **Roc 0.1.0** (the Zig rewrite) on the **basic-cli 0.29.0** platform. It talks to a local **llama.cpp** server through its OpenAI-compatible API. The name is Italian for "nest", the nest of the mythical Roc bird.

Work only inside this repository. Don't read other projects or folders next to it. The one exception is the basic-cli source in Roc's package cache (see below).

## Status

On start, nido reads `nido.json`, fetches `/models` once, and uses the first loaded model (its first alias, else its id). The `› ` loop runs the agent loop for each line: streamed, full history, system prompt from `Prompt.system` (with the UTC time the conversation started), tools `read_file` and `list_dir`, at most `Agent.max_steps` (8) steps. It streams reasoning dimmed, then the answer, as they arrive, and prints one yellow `› reading <path>` / `› listing <path>` line per tool call. Commands: `/models`, `/clear` (resets the history to the system prompt), `/exit`. `/help` and `/mode` are shown dim as planned (`View.planned`); they and unknown `/commands` print a note instead of going to the model.

## Layout

```
src/
  main.roc              composition root: plugs the adapters into the ports, starts the REPL
  llm/                  a tiny AI-SDK-like library; all I/O through the Transport port
    Transport.roc       port types: Request, Response, Chunks, Streamed, Client { base_url, send!, stream! }
    Chat.roc            streamed chat request, delta parsing, joining deltas into a Reply
    Models.roc          /models request + parsing, first_loaded
    Sse.roc             split streamed bytes into `data:` events, pure
    Llm.roc             public API: stream!, list_models!
  agent/                what makes nido an agent
    Prompt.roc          the system prompt, a template with the start time
    Tools.roc           the Files port, tool definitions, argument and path checks, result texts; run!
    Agent.roc           the tool loop: pure decide, run! via ports
    Session.roc         the API for user interfaces: Ports, Deps, connect!, new_history!, ask! (reports Events), models!
  adapters/             driven side: implement the ports with basic-cli
    HttpTransport.roc   Transport.Client's send! and stream! (basic-cli Http)
    Files.roc           Tools.Files (basic-cli Path)
    Config.roc          nido.json
    Clock.roc           Session.Ports.now! (basic-cli Utc)
  cli/                  driving side: the terminal interface
    Ansi.roc            escape codes
    View.roc            all printed text, including View.event for Session events; pure
    Repl.roc            the `› ` loop: reads lines, calls Session, prints View output
```

Dependencies point inward: `cli/` → `agent/` → `llm/`; `adapters/` → port types in `agent/` and `llm/`; only `main.roc` sees everything.

Rules:
- `llm/` and `agent/` never import `pf.*`. Effects go through ports (records of `!` functions) and stay tiny; logic lives in pure functions.
- A port is defined by the module that uses it (`Transport.Client` in `llm/`, `Tools.Files` and `now!` in `agent/`); its adapter lives in `adapters/`. A new port (e.g. `approve!`) goes into `Session.Ports` and `Session.Deps`.
- Only `main.roc` imports `adapters/`. `cli/` talks to the core only through `Session` (plus `llm/` and `agent/` types for display), and never decides anything: progress comes as `Session.Event`, which `View` renders.
- Test pure functions with `expect`. An `expect` can't call an effectful function, not even with a fake port.
- Errors are tags (`TransportErr(Str)`, `BadStatus(U16, Str)`, `NoneLoaded`, ...). `View.error` turns them into text.
- Tool results are always a sentence for the model, never empty. Paths must stay inside the project (no `..`, absolute paths, `~` or drive letters).

Commands ([Task](https://taskfile.dev)): `task dev`, `task check`, `task test`, `task fmt`, `task build` (to `dist/nido.exe`), `task start`, `task clean`. Pass arguments after `--`.

## Goals and decisions

- **A CLI, not a TUI.** Append-only output styled with ANSI codes. No redrawing, panes or TUI library.
- **Everything by hand.** No SDK: nido does the tool loop, SSE parsing and joining of streamed tool calls itself.
- **Keep the core pure.** Request building, response decoding, the tool loop's decisions and all printed text are pure and tested.
- **Use basic-cli.** Build a custom platform only if basic-cli lacks something concrete (e.g. sandboxing).
- **Small local models.** Prompts and tool descriptions are short imperative lines, one rule each.
- **Configuration.** `nido.json` (gitignored; copy `nido.example.json`): `{ "model_url": "http://.../v1" }`. The model is not configured; nido uses the loaded one.

## llama.cpp server

- Router mode: the model is picked per request. `GET /v1/models` lists models with `status.value` (`loaded`, `unloaded`, `loading`) and `aliases` (may be empty).
- `POST /models/load` (server root, not `/v1`) with `{"model": "<id>"}` loads a model.
- Streaming (`"stream": true`): `data: {json}` lines, a blank line after each, then `data: [DONE]`. Each chunk has `choices[0].delta`; the first delta is `{"role":"assistant","content":null}`, then `reasoning_content` or `content` pieces; the last has `finish_reason` and an empty delta.
- A reply with tool calls has `"content": ""` and `finish_reason: "tool_calls"`. Each call: `{ "id", "type": "function", "function": { "name", "arguments": "<JSON string>" } }`.
- No API key is needed.

## Roadmap

1. **Ctrl+C:** stops the answer, not the program. `Signal.catch!([Interrupt])` at startup; a chunk then yields `Interrupted` (`Llm.stream!` returns `Broken(partial, Interrupted)`); acknowledge with `Signal.poll!()`. `Stdin.line!` at the prompt returns `Interrupted` too.
2. **More tools:** `write_file` / `edit_file`, `run_command`.
3. **Approval:** between receiving a tool call and running it, through an `approve!` port (single key: y/n/a). A denied call still gets a result ("The user denied this command."). Later per tool in `nido.json`: `"approval": { "read_file": "allow", "run_command": "ask" }` with `allow` / `ask` / `deny`; unlisted tools default to `ask`, except read-only ones.

## Open questions

- **Model loading.** The spinner stays until the first token, so loading and reading the prompt look the same. A `/models` check before every turn was dropped as too noisy. nido also refuses to start while a model is `loading`.
- **Multiline input (postponed).** `Stdin.line!` sends every line as its own message, and Shift+Enter looks like Enter. Options, simplest first: a trailing `\` continues the line; a `"""` line starts and ends a block; bracketed paste (`ESC[?2004h`, untested on Windows); raw mode with our own line editor.

## Environment

- Roc **0.1.0** on PATH as `roc`; Windows 11, Git Bash.
- `roc <file>.roc` runs, plus `roc build`, `check`, `test`, `fmt`, `repl`, `deps`. There is no `roc update`: to update the platform or a package, edit its URL (it contains a content hash).

## basic-cli 0.29.0

The platform source is cached at `%LOCALAPPDATA%/roc/packages/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC/`. Look APIs up there; the doc comments are good. `Request` and `Response` come from the `roc-lang/http` package (in the header of `src/main.roc`), which basic-cli doesn't re-export.

APIs for the roadmap: `Http.send_streaming!` (then `.chunks()`), `Cmd.capture!` / `Cmd.spawn!` (timeouts, stdin), `Signal.catch!` / `Signal.poll!` (Ctrl+C), `Tty.enable_raw_mode!` + `Stdin.bytes!` (single keys), `Path.write_utf8!`. Time: only `Utc.now!()` and `.to_iso_8601()`; there is no local time zone.

For a line editor, [roc-ansi](https://github.com/lukewilliamboswell/roc-ansi) parses raw key presses. Untested with Roc 0.1.0; for colors, plain ANSI strings are enough.

## Roc 0.1.0: verified facts

Most material online uses older syntax. Avoid `when ... is`, `List Str`, `f arg` and `\x ->`. Docs: https://www.roc-lang.org/tutorial/

- **Modules:** every file `Foo.roc` defines a nominal type `Foo`; only items in its `.{ }` block are exported. Plain functions: `Foo :: [].{ f = ... }`. Type aliases can live in the block too.
- **Imports:** relative to the file (`import ./Foo`, `import ../llm/Chat`), `import pf.Stdout`, `import http.Request`, `import "system.md" as text : Str` (embedded at compile time). Top level only, no cycles.
- **Nominal types** need `is_eq : _` in their block to use `==`.
- **Control flow:**
  - A `match` branch that assigns a `var` or uses `return` must be wrapped in `{ }`.
  - `match` handles tuples, string literals, or-patterns (`Ok("/exit") | Err(EndOfInput)`), guards and patterns inside tag payloads.
  - Code after `while True { ... }` is unreachable; return from inside the loop. There is no `continue`.
  - `for x in list { ... }` and `var $x` work in effectful code.
- **Errors:**
  - `?` on a function's last expression is a type error; bind it and return `Ok(x)`, or use `.map_err`.
  - `expr ? Tag` wraps the error in a tag. `effect!(x) ?? {}` ignores an effect's error.
- **Tags are not functions:** write `map_ok(|x| ReadFile(x))`, not `map_ok(ReadFile)`.
- **Ports:** pass functions in a record and call them as `(ports.send!)(req)`; the parentheses are required.
- **Strings:** no `"""` strings; use `Str.join_with(list, "\n")` (not `list.join_with`). `"\u(1b)"` escapes work. Interpolated values must already be `Str`.
- **Records:** a one-field shorthand record needs a trailing comma: `{ path, }`.
- **Builtins:** there is no `List.range`; `list.set(i, x)` returns a `Try`; `Str.repeat`, `.concat`, `Str.replace_each`, `Str.split_on`, `.contains`, `.keep_if`, `.take_first` work.
- **Numbers:** literals default to `Dec`; write `404.U16` or `0.U64` where needed.
- **basic-cli:** `IOErr` is nominal; compare with `err == NotFound`, describe with `err.to_str()`. `Path.type!` gives `IsFile` / `IsDir` / ...; `Path.list!` returns full paths, so get names with `Path.display(Path.filename(p) ?? p)`.
- **JSON:**
  - `Json.parse` / `Json.to_str` are built in. Unknown fields are ignored; a missing field fails.
  - A field that may be missing or `null` decodes as `Try(Try(T, [Null]), [Missing])` (`Chat.Field(T)`); `value_or` in `Chat.roc` picks a default. A `null` in a field you don't decode is ignored. A default (`T := { content : Str ?? "" }`) works for a missing field but fails on `null` ([roc#13616](https://github.com/roc-lang/roc/issues/13616); the maintainer plans `Try(_, [Null, Missing])` later).
  - Defaults need a nominal record with `is_eq : _` and `parser_for : _` (each on its own line); they aren't allowed in structural records.
  - Differently shaped objects can't share one list: encode each with `Json.to_str` and join the array by hand.
- **Tests:**
  - `task test` runs the `expect`s of all modules imported from `main.roc`. Check through `main.roc` too; checking a nested module alone can fail to resolve its imports.
  - To try effectful code, write a throwaway app inside `src/` (apps can't import above their folder) and delete it afterwards.
- **Streams:** `Stream` is a builtin; consume one with `for! item in stream { bytes = item? ... }` and map it with `.map`. A `Stream` can live in a port's types (`Transport.Chunks`). `Http.send_streaming!(req, { idle_timeout: NoTimeout })` returns at the headers; `response.chunks()` yields the body, `response.read_to_end!(NoLimit)` the rest.
- `roc fmt` indents with tabs.

When something here turns out wrong, or an open question gets answered, update this file.
