# AGENTS.md

Notes for coding agents working in this repo.

**nido** is a lightweight coding agent for the terminal, written in **Roc 0.1.0** (the Zig rewrite) on the **basic-cli 0.29.0** platform. It talks to a local **llama.cpp** server through its OpenAI-compatible API. The name is Italian for "nest", the nest of the mythical Roc bird.

Work only inside this repository. Don't read other projects or folders next to it. The one exception is the basic-cli source in Roc's package cache (see below).

## Status

On start, nido reads `nido.conf`. Without one, a setup asks for the server URL (gaps filled: `127.0.0.1:9931` → `http://127.0.0.1:9931/v1`; checked right away, waiting while no server answers, Ctrl+C there asks again), then statistics and thinking as numbered lists at a `setup › ` prompt; it writes `config/default.conf` with the answers set and the default permissions (Ctrl+C or Ctrl+D quits and writes nothing). Then it fetches `/models` and uses the preferred model (`model` in `nido.conf`) if the server lists it: right away if loaded, else after loading it or waiting for it (`loading <name>… 12s`, checking every second). Without one, or if it's gone, a numbered picker asks at a `model › ` prompt (server order, dim `loaded`, `•` before the current model); picking loads the model and saves it as preferred. A failed load prints the error and shows the picker again. Models are shown by their first alias, else their id. The `› ` loop runs the agent loop for each line: streamed, full history, system prompt from `Prompt.system` (with the UTC time the conversation started and the shell, e.g. `Commands run in bash on Windows.`), tools `read_file`, `list_dir`, `write_file`, `edit_file` and `run_command`, at most `Agent.max_steps` (8) steps. A `write_file` or `edit_file` call is checked first (path rules, which also block `.git/` and `nido.conf`; the file is read; for an edit, `old_text` must occur once, or any number of times with `replace_all`, matched with `\r\n` read as `\n`): one that can't work goes back to the model and shows as `› write <path>` / `› edit <path>` with the message dimmed. Otherwise nido shows a preview (`› write <path>  (new file, 12 lines)` or `(3 lines, replaces 40)`, then the first 10 lines numbered; `› edit <path>:<line>`, `(5 places)` with `replace_all`, then the old lines red with `-` and the new ones green with `+`) and asks `allow? y yes · n no · a always (this session)`; anything else asks again. `a` allows that tool until `/new` (`allowed`, passed into `Session.ask!` and returned; `Repl` keeps it). After `n`, `why? (Enter to skip)`: the result is "The user denied this: <reason>", or without one "The user denied this. Don't try it again; ask the user what to do instead."; the reply's remaining calls are skipped (dim `› skipped write <path>`, "Not run: the user denied an earlier call."). Ctrl+C or Ctrl+D at either question stop the turn like Ctrl+C during an answer (`Approve.roc`, the `approve!` port). Writes create missing folders; writes and edits keep a file's line endings (CRLF stays CRLF). `run_command` is asked the same way (`› run  <command>`) and runs in the shell `Shell.detect!` picked at start: Git for Windows' bash (at its install paths only; `bash` on PATH may be WSL's), else `cmd /c`; bash or sh elsewhere. stdout and stderr come as one stream, stdin is empty; a dim status line counts while it runs (`running · 47s · <last output line>`), then its last 5 lines show dimmed, plus `exit code 1` if not 0. Ctrl+C kills it (and the processes it started) and ends the turn; after `RunCommand.timeout_ms` (10 min) it is killed too. The model gets the exit code first, then the output (long output: the first 20 and last 80 lines). Until text shows, a dim status line says what the server does: `waiting…`, `reading prompt · 61%`, `thinking…`; while a tool call streams in, `writing a tool call · write_file · 3.2 kB`. It streams reasoning dimmed (or, with `thinking = collapsed`, one dim line per step that counts, `thinking for 2s · 340 tokens`, and becomes `thought for 12s · 340 tokens` when the answer starts or the step ends), then the answer, as they arrive, and prints one yellow `› reading <path>` / `› listing <path>` line per tool call run without asking, with a dim note when it's done (`2 lines`, `9 entries`, `not found`; each tool module's `note`); an approved call gets the note on its own line after `allow?` (`created · 2 lines`, `edited · 5 places`; none for commands, which show their output). After the answer (unless `statistics = no`), a dim line sums up the turn: `1.7k in · 262 out · 14.7 tok/s · 58s · context 2% of 32.8k` (prompt tokens read, tokens generated, generation speed, the turn's time, context in use of the model's context size). Ctrl+C stops the answer (dim `Interrupted.`); the history keeps the turn up to there, ending in an assistant message with the answer so far and `[Interrupted by the user]` (`interrupted` in `Agent.roc`); at the prompt it exits quietly, like `/exit` and Ctrl+D. The start screen shows `nido · connecting to <host>…` (dim) until `/models` answers. If no server answers, it says so and waits (`waiting for the server… 14s`, checking after a 1 s pause each time; Ctrl+C quits), then clears the screen. Then it shows `nido · <model>`, the folder (dim) and a hint to `/help`. Commands: `/help` (lists commands and keys), `/tools` (asks for each tool in turn at a `tools › ` prompt: `allow`, `ask` or `deny`, Enter keeps, Ctrl+C cancels; saved in `nido.conf` and applied from the next message, the conversation is kept: `Session.with_permissions` rebuilds the system prompt with the original start time and forgets "always"; a denied tool is left out of the tool list, and for `run_command` the shell line goes from the prompt; a call to it anyway gets "This tool is turned off."), `/setup` (the same questions with the current values; applies at once; a new URL keeps the current model if that server lists it, else the picker shows; Ctrl+C cancels without saving), `/model` (the picker; Enter, Ctrl+C or Ctrl+D keep the current model with a dim `Model unchanged.`, the conversation is kept; Ctrl+C while loading stops waiting and keeps the old one), `/new` (resets the history to the system prompt and forgets "always", clears the screen and shows the title again), `/exit`. Unknown `/commands` print a note instead of going to the model.

## Layout

```
src/
  main.roc              composition root: loads the config, plugs the adapters into the ports, starts the REPL
  llm/                  a tiny AI-SDK-like library; pure, all I/O through the Transport port
    Transport.roc       port types: Request, Response, Chunks, Streamed, Client { base_url, send!, stream! }
    Chat.roc            streamed chat request, delta parsing, joining deltas into a Reply
    Models.roc          /models and /models/load: requests, parsing, Status
    Sse.roc             split streamed bytes into `data:` events
    Llm.roc             public API: stream! (passes a state from event to event), list_models!, load_model!, their errors (StreamErr, ListErr, LoadErr)
  agent/                what makes nido an agent; pure, effects through ports
    Prompt.roc          the system prompt from system.md, with the start time and the shell
    system.md           the system prompt (embedded); `{now}` becomes the start time, `{shell}` the shell
    Tools.roc           all (the tools), find, Permissions (a list, defaults, permission), the Files and Shell ports, Action (one tag per tool, named like it), CommandEvent, definitions, prepare! (check, read before a write or edit), perform!, spec, name, summary
    Tool.roc            what every tool is and shares: Spec (exported by each tool module as `tool`: name, purpose, verbs, default permission, definition), Permission, lines (`12 lines`), path_in (the `{"path"}` argument), check_path, check_writable (no `.git/`, `nido.conf`)
    tools/              the tools, one pure module each
      ReadFile.roc      tool, parse (arguments → path or message), result text, note
      ListDir.roc       the same for list_dir
      WriteFile.roc     the same for write_file, plus Write (the checked write), prepare (with the file as read), text (in the file's line endings)
      EditFile.roc      the same for edit_file, plus Edit (the checked edit), prepare (the edit applied to the file as read)
      RunCommand.roc    the same for run_command, plus Outcome and timeout_ms
    Agent.roc           the tool loop: Ports, Turn, Ending, run!; pure decide and needs_asking
    Session.roc         the API for user interfaces: Ports (one field per adapter), Clock, Save, Active, Settings, Display, Permissions, Conversation, new_conversation!, with_permissions, ask! (reports AskEvents, with a step's Thought)
    Server.roc          connect! and select! (report WaitEvents), start (the preferred model or the picker), models!
  config/               nido.conf as text; pure
    KeyValue.roc        the line format: parse, get, set
    Config.roc          the keys: Settings (shaped like the file: `display`, `permissions`), Error, parse (defaults, allowed words; a `tools.<name>` key per tool in `Tools.all`), with_model, with_settings, with_permissions, template (default.conf)
    default.conf        the nido.conf written on first start (embedded)
  adapters/             effects only: each exports its finished port, built with basic-cli
    HttpTransport.roc   client: a Transport.Client for a URL (basic-cli Http)
    Files.roc           port: Tools.Files (basic-cli Path)
    Shell.roc           detect!: Tools.Shell for the shell found (Cmd spawn!, a read every second, kill on Ctrl+C or timeout)
    ConfigFile.roc      load! (or `fresh` if missing), save: Session.Save for nido.conf (basic-cli Path)
    Clock.roc           port: Session.Clock (basic-cli Utc, Sleep)
  cli/                  driving side: the terminal interface
    Ansi.roc            escape codes
    View.roc            text for start-up, the picker, commands and errors, plus accent, block and status_line; pure
    ChatView.roc        text while the model answers: ChatView.event for AskEvents (the stream, collapsed thinking), the usage line; pure
    ToolView.roc        text for tool calls: started, finished, refused, skipped, a command's progress and end, previews and the approval question; pure
    Input.roc           what the user typed, pure: server_url, choice (numbered lists), answer (y/n/a)
    Start.roc           start-up: connect, preferred model or picker, load
    Setup.roc           first! and change! (/setup): url, statistics, thinking; permissions! (/tools); saves at the end
    Picker.roc          pick!: the numbered list and the `model › ` prompt
    Approve.roc         ask!: Session.Ports.approve!, the preview and `allow?` until y or n
    Repl.roc            the `› ` loop and its commands (/model, /new, ...)
```

Dependencies point inward: `cli/` → `agent/` → `llm/`; `config/` → `agent/` (for `Tools.all` and `Tools.Permissions`); `adapters/` → port types in `agent/` and `llm/`, and `config/`; only `main.roc` sees everything. Only `adapters/` and `cli/` (and `main.roc`) touch `pf.*`.

Rules:
- `llm/`, `agent/` and `config/` never import `pf.*`. Effects go through ports (records of `!` functions) and stay tiny; logic lives in pure functions.
- A port is defined by the module that uses it (`Transport.Client` in `llm/`, `Tools.Files` and `Session.Clock` in `agent/`); its adapter lives in `adapters/` and exports it finished (`Files.port`), so `main.roc` only plugs them in. A new port goes into `Session.Ports` as one field.
- Only `main.roc` imports `adapters/`. `cli/` talks to the core only through `Session` and `Server` (plus `llm/` and `agent/` types for display), and never decides anything: progress comes as `Session.AskEvent` / `Server.WaitEvent`, which `ChatView`, `ToolView` and `View` render.
- Export only what other modules use; tests in the same file can call private helpers.
- Test pure functions with `expect`. An `expect` can't call an effectful function, not even with a fake port.
- File layout: imports, a short `##` module doc, the exported block, private helpers, then `# Tests` at the end (test helpers included, with `#` comments). Doc comments are one or two lines and say what the name doesn't.
- A new tool gets its own module in `agent/tools/` (`tool : Tool.Spec`, `parse`, `result`, `note`, all pure) and an entry in `Tools.all`; the config key, `/tools`, the definitions and the verbs follow from that. Then a case in `Tools.Action`, a branch each in `Tools.prepare!`, `Tools.perform!` and `Tools.spec` (and `ToolView` for `doing` / `preview`), and its port function in `Tools.Files`. Tools that change files use `Tool.check_writable`.
- Errors are tags (`TransportErr(Str)`, `BadStatus(U16, Str)`, `LoadFailed(Str)`, ...). `View.error` turns them into text.
- Spacing: every printed block (reasoning, answer, a step's tool calls, the usage line, a message like `Tools saved …`, the prompt) starts with one blank line and ends at the start of a line; nothing adds a blank line after itself. Print messages with `View.block(text)`; `View.prompt` brings its own blank line. Lines that belong together stay together (tool calls of one step, a preview and its question, a command and its last lines). A status line (`waiting…`, `loading…`, `checking…`) stands where the next block's first line goes, so whatever replaces it doesn't add another blank line; a turn that ends without text erases the status line and moves up one line (`Ansi.up`).
- Tool results are always a sentence for the model, never empty. Paths must stay inside the project (no `..`, absolute paths, `~` or drive letters).

Commands ([Task](https://taskfile.dev)): `task dev`, `task check`, `task test`, `task fmt`, `task build` (to `dist/nido.exe`), `task start`, `task clean`. Pass arguments after `--`.

## Goals and decisions

- **A CLI, not a TUI.** Append-only output styled with ANSI codes. No redrawing, panes or TUI library; the only cursor moves are replacing the status line and, when it goes unused, moving up one line.
- **Everything by hand.** No SDK: nido does the tool loop, SSE parsing and joining of streamed tool calls itself.
- **Keep the core pure.** Request building, response decoding, the tool loop's decisions and all printed text are pure and tested.
- **Use basic-cli.** Build a custom platform only if basic-cli lacks something concrete (e.g. sandboxing).
- **Local models, small to large.** Prompts and tool descriptions are short imperative lines, one rule each, so small models (tried on the development machine) cope. The real target is bigger models on a separate machine over the network, so don't rule out a feature only because tiny models can't handle it.
- **llama.cpp only, for now.** Other local engines (vLLM, Ollama, LM Studio, ...) may come later: a plain OpenAI-compatible baseline in `llm/` (optional `status`, `stream_options.include_usage`, both reasoning field names, an optional API key), with llama.cpp's extras (loading, progress, timings, context size) as an optional engine layer.
- **Not planned:** MCP, subagents, skills. Each is a project of its own; the core agent comes first.
- **Configuration.** `nido.conf` (gitignored; written by the setup on first start, `/setup` changes it): blank lines, `#` comments, `key = value` (values raw, trimmed). Strict: bad lines, unknown or repeated keys are errors with the line number. Nested settings use dotted keys. Keys: `url = http://.../v1`, `model = <id>` (the preferred model; nido rewrites only that line with `KeyValue.set`, and only when it changes), `display.statistics = yes|no`, `display.thinking = full|collapsed` and `tools.<tool> = allow|ask|deny` for `read_file`, `list_dir` (default `allow`), `write_file`, `edit_file`, `run_command` (default `ask`). A missing key gets its default (except `url`); a word not allowed is an error (`BadValue`). nido never unloads models; the router evicts when full.

## llama.cpp server

- Router mode: the model is picked per request. `GET /v1/models` lists models with `status.value` (`loaded`, `unloaded`, `loading`) and `aliases` (may be empty).
- `POST /models/load` (server root, not `/v1`) with `{"model": "<id>"}` returns at once with `{"success":true}`; the status then goes `loading` → `loaded`. Already loaded: 400 `model is already running`; unknown id: 404. `POST /models/unload` works the same way (400 `model is not running`).
- Loading a model leaves the others loaded. `GET /props` (root) has `max_instances` (4 by default) and `models_autoload: true`: a chat request naming an unloaded model loads it first, silently.
- Streaming (`"stream": true`): `data: {json}` lines, a blank line after each, then `data: [DONE]`. Each chunk has `choices[0].delta`; the first delta is `{"role":"assistant","content":null}`, then `reasoning_content` or `content` pieces; the last has `finish_reason` and an empty delta.
- A reply with tool calls has `"content": ""` and `finish_reason: "tool_calls"`. Each call: `{ "id", "type": "function", "function": { "name", "arguments": "<JSON string>" } }`.
- `"return_progress": true` adds `prompt_progress: { total, cache, processed, time_ms }` to chunks with an empty delta while the prompt is read: one at 0% when a slot starts, then one per batch (seconds apart on slow machines). `processed` runs from `cache` to `total`. The headers come with that first chunk, so before it the server is silent (connecting, queued, loading a model).
- The last chunk has `timings`: `cache_n`, `prompt_n` (read, without the cache), `prompt_ms`, `predicted_n`, `predicted_ms` (and `*_per_second`). The context in use after a request is `cache_n + prompt_n + predicted_n`.
- A loaded model's entry in `/v1/models` has `meta.n_ctx`, the context of one slot (the most one request can use); `context_length` is the training context. Unloaded models have no `meta`.
- Without other output the server sends a `:` comment every 30 s (`--sse-ping-interval`); `Sse` skips it.
- No API key is needed.
- Use `127.0.0.1`, not `localhost`: llama.cpp listens on IPv4 only, and on Windows basic-cli tries `::1` first, which costs about 340 ms per request.

## Roadmap

1. **More tools** (planned in `plans/tools.md`): `write_file`, `edit_file` and `run_command` are done.
2. **Approval** (same plan): done (y/n/a, the denial reason, skipping after a denial, `/tools` with `allow` / `ask` / `deny` per tool). Open: refusing edits of files the model hasn't read; a memory limit for command output.
3. **Search:** a `search` tool (text or regex across the project, results as `path:line: text`), so the model finds code without walking folders. Pure Roc over `Tools.Files`, or `rg` through `Cmd` if installed.
4. **Project instructions:** `AGENTS.md` from the working directory in the system prompt, plus OS, shell and project folder.
5. **Context management:** warn near the model's context size, then shorten old tool results in the history, later summarize older turns.
6. **Files in parts:** `offset` / `limit` (lines) for `read_file`, so large files can be read past `max_lines`.
7. **Safety for edits:** warn when the folder isn't a git repository; maybe show `git diff` after a turn that changed files.
8. **Step limit:** raise `Agent.max_steps` (8) once edit and test loops exist.
9. **Sessions:** save each conversation to disk as it goes (one JSON line per message), list and resume earlier ones, search them. Open: where they live (in the project, gitignored, or per user), and how a resumed session fits the model's context (see 5).

## Open questions

- **Model loading.** Loading looks like `waiting…`: nothing arrives before a slot starts. A live elapsed time needs a timer, which basic-cli can't give while a call blocks; an idle timeout as a tick fails before the headers (see Idle timeouts). A `/models` check before every turn was dropped as too noisy. Answered for loads nido starts or waits for (start-up, `/model`): it checks `/models` every second, which gives a live counter. Still open for the autoload a chat request triggers.
- **Multiline input (postponed).** `Stdin.line!` sends every line as its own message, and Shift+Enter looks like Enter. Options, simplest first: a trailing `\` continues the line; a `"""` line starts and ends a block; bracketed paste (`ESC[?2004h`, untested on Windows); raw mode with our own line editor.

## Environment

- Roc **0.1.0** on PATH as `roc`; Windows 11, Git Bash.
- `roc <file>.roc` runs, plus `roc build`, `check`, `test`, `fmt`, `repl`, `deps`. There is no `roc update`: to update the platform or a package, edit its URL (it contains a content hash).

## basic-cli 0.29.0

The platform source is cached at `%LOCALAPPDATA%/roc/packages/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC/`. Look APIs up there; the doc comments are good. `Request` and `Response` come from the `roc-lang/http` package (in the header of `src/main.roc`), which basic-cli doesn't re-export.

APIs for the roadmap: `Tty.enable_raw_mode!` + `Stdin.bytes!` (single keys). Commands (`adapters/Shell.roc`): `Cmd.new(...).stdin(Null).stdout(Pipe).stderr(MergeWithStdout).manage_tree(True).spawn!()`, then `child.read!(Duration.seconds(1))` returns a piece, `Err(EndOfInput)` when done (then `wait!` for the status), or `Err(CmdErr(err))` with `err == IOErr(TimedOut)` after a quiet second; `close!` kills. `Cmd.Output` fields (`.status`) are readable. `System.target!().os()` tells Windows apart; `Cmd.check_available!` checks a program or a path; `Monotonic.elapsed!` for durations; `Str.from_utf8_lossy`. Time: only `Utc.now!()` and `.to_iso_8601()`; there is no local time zone.

Ctrl+C: after `Signal.catch!([Interrupt])` (in `main.roc`), Ctrl+C makes the running blocking call return `Interrupted`: `send_streaming!` before the headers, a body chunk, `Stdin.line!`, `Sleep.millis!` (returns at once; after `Signal.poll!()` the next sleep runs normally). It stays pending until `Signal.poll!()`, and meanwhile *every* blocking call fails with `Interrupted`, `Stdout`/`Stderr` writes included (a `?` on one then ends the program). So `HttpTransport` acknowledges it right where it returns `Interrupted`, and `Repl` polls before each prompt for one pressed at any other moment. In a console, Ctrl+C also reaches parent processes: `task` kills nido (`task: Signal received`), so try Ctrl+C with `dist/nido.exe` run directly.

Idle timeouts: a `Timeout` while reading the body leaves the response usable (a new `chunks()` continues); one while waiting for the headers loses the request.

For single keys or a line editor, [roc-ansi](https://github.com/lukewilliamboswell/roc-ansi) 0.14.0 (`ANSI.parse_raw_stdin`) is written for Roc 0.1.0.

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
  - A catch-all `Err(other) => return Err(other)` doesn't narrow: `other` keeps the tags matched above, so forward them one by one.
  - `expr ? Tag` wraps the error in a tag. `effect!(x) ?? {}` ignores an effect's error.
- **Unannotated functions:** a method call on a tag payload (`BadLine(n) => n.to_str()`) fails at call sites that never pass that tag ("type never resolved"). Move it into an annotated helper (`at_line : U64 -> Str`).
- **Generic `==`:** `==` on a type variable (`a`) fails in an annotated function ("doesn't have a is_eq method"); leave such helpers unannotated.
- **Closed error unions:** a value typed `[SaveFailed(Str)]` can't be passed where a larger closed union is expected (e.g. `View.error`); rebuild it in a match: `Err(SaveFailed(msg)) => View.error(SaveFailed(msg))`.
- **Record update:** `{ ..ports, client: other }` copies a record with fields replaced.
- **Widening through a lambda:** a port typed `[Started(Str), Skipped(Str)] => {}` accepts `|event| on_event!(event)` where `on_event!` takes a larger union (`Agent.Ports.on_tool!`).
- **Tags are not functions:** write `map_ok(|x| ReadFile(x))`, not `map_ok(ReadFile)`.
- **Closures** can't reassign a `var` of the enclosing function. To keep state across callbacks, pass it in and return it (as `Llm.stream!` does).
- **Ports:** pass functions in a record and call them as `(ports.send!)(req)`; the parentheses are required.
- **Strings:** no `"""` strings; use `Str.join_with(list, "\n")` (not `list.join_with`). `"\u(1b)"` escapes work. Interpolated values must already be `Str`.
- **Records:** a one-field shorthand record needs a trailing comma: `{ path, }`. An annotated record parameter is closed: passing a record with more fields is a type error, so build one with just the fields.
- **Reserved words:** `var` can't be a name (e.g. a loop variable).
- **Builtins:** there is no `List.range`; `list.set(i, x)` returns a `Try`; `Str.repeat`, `.concat`, `Str.replace_each`, `Str.split_on`, `.contains`, `.keep_if`, `.take_first`, `.count_utf8_bytes()`, `U64.from_str` work. There is no `List.walk`; use a `for` loop.
- **Numbers:** literals default to `Dec`, also in `var $n = 0` (so `$n.to_str()` isn't `"1"`; write `0.U64`); write `404.U16`, `0.U64` or `0.F64` where needed. `F64` has no `round`; use `x.round_to_u64_try()` (rounds) or `x.to_u64_wrap()` (truncates). `Dec` has `round` and `round_to`.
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
