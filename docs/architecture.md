# Architecture

How nido is built: rings of modules, one word per idea, one voice for every
string. Read this before adding a module, a type or a message.

## The shape

```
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

- **`llm/`** speaks the OpenAI-compatible wire: requests, SSE, replies, models.
- **`agent/`** is the loop and its tools: `Agent` decides, `Tools` checks and
  runs, `Session` holds a conversation, `Server` connects and loads.
- **`config/`** is `nido.conf` as text and as types.
- **`cli/`** drives the core and prints what happens.
- **`adapters/`** touch the disk, the network and the shell: each exports a finished port, built with
  basic-cli.
- **`main.roc`** plugs the adapters into the ports and starts the REPL.

The three inner rings are pure: no `pf.*`, no I/O except through ports.
`cli/` and `adapters/` share the outer ring and never see each other.

## The way of a line

What happens to a line the user types. The rings say who may see whom; this says who
calls whom.

```
  you type                                                nido prints
     │                                                         ▲
     ▼                                                         │
╭─ Read ─╮   ╭─ Input ─╮   ╭─ Repl ───╮   ╭─ commands/ ──╮   ╭─ views/ ─╮
│  line  │──▶│ command │──▶│ dispatch │──▶│ State ⇒ State│──▶│   text   │
╰────────╯   ╰─────────╯   ╰────┬─────╯   ╰──────┬───────╯   ╰──────────╯
                                │ a message      │                 ▲
                                ▼                ▼                 │
                          ╭─ Session ─╮     ╭─ Server ─╮           │
                          │  a turn   │     │ a model  │           │
                          ╰─────┬─────╯     ╰────┬─────╯           │
                                ╰──── events ────┴─────────────────╯
```

A command decides nothing by itself but the order: ask, call the core, say what came of
it, return the next `State`. `cli/commands/` and `agent/tools/` mirror each other: what
the user can do, and what the model can do.

## The modules

```
src/
  main.roc              load the config, plug the adapters into the ports, start the REPL
  llm/                  a tiny AI-SDK-like library
    Transport.roc       the port: Request (with headers), Response, Streamed, Client
    Sse.roc             streamed bytes into `data:` events
    Provider.roc        the server profiles: presets, URLs, auth headers, destination
    Chat.roc            the capability-gated chat request, tolerant event decoding, stored messages
    Models.roc          /models and /models/load: provider URLs, tolerant parsing, chat filter
    Llm.roc             the API: Endpoint, stream!, list_models!, load_model! and their errors
  agent/                what makes nido an agent: the loop and its tools
    Agent.roc           the tool loop: Ports, Turn, Ending, run!
    Session.roc         the API for user interfaces: Ports, Conversation, session_id, ask!, AskEvent
    Transcript.roc      the saved shape of a conversation: Store, rows, title, relative time, session id
    Server.roc          connect! (wait for it), reach! (ask once), select! (load), WaitEvent
    Prompt.roc          the system prompt: its rules, context and AGENTS.md
    Tools.roc           all tools, Permissions, Action, Approval, the Files and Shell ports
    Tool.roc            what every tool is and shares: Spec, Permission and its words, parameters
    Text.roc            a text's lines and size: line endings, counts, shortening, comparing
    ProjectPath.roc     paths inside the project: segments, allowed, writable, same file
    Page.roc            one page of a long list: offset, `[Showing … of …]`, past the end
    Glob.roc            glob matching shared by Grep and FindPath
    tools/              one module per tool: tool, parse, result, note
      ReadFile.roc
      ListDir.roc
      Grep.roc          plus Query, State
      FindPath.roc      plus Query
      WriteFile.roc     plus Write and prepare (the file as read, its line endings)
      EditFile.roc      plus Edit and prepare (the edit applied to the file as read)
      DeletePath.roc    plus Checked, Deletion and prepare
      MovePath.roc      plus Checked, Presence and prepare
      RunCommand.roc    plus Output, Outcome and timeout_ms
  config/               nido.conf and .env as text
    KeyValue.roc        the line format: parse, get, set
    Config.roc          nido.conf as types: Display, Setup, Settings, Save (the port), Error, template
    Env.roc             .env as a name/value map: parse, lookup, put, set, Save (the port), Error
  cli/                  the terminal interface
    Repl.roc            the `› ` loop: read a line, run its command or ask the model
    State.roc           what a run remembers: World, State, Open, Default, and every way they change
    Start.roc           from launch to the first state: setup if needed, connect, model, title
    Pick.roc            questions with an answer to type: the loop, the numbered lists, the model picker
    Approve.roc         Session.Ports.approve!: the preview and `allow?`
    Read.roc            one line after a prompt; a Ctrl+C is acknowledged here
    Print.roc           text out: the only writes to stdout and stderr in cli/
    Input.roc           the command table, and what the user typed: a command, a choice, a URL
    commands/           what the user can do, one module per slash command, in the order of /help
      StartSession.roc    /new
      SwitchModel.roc     /model
      SwitchProvider.roc  /provider
      ConfigureSetup.roc  /setup, and the first start
      ChooseTools.roc     /tools
      ShowContext.roc     /context
      ResumeSession.roc   /resume
    views/              every word nido prints, as pure text
      ChatView.roc      while the model answers: the stream and the usage line
      ToolView.roc      tool calls, previews and command output
      ListView.roc      lists to pick from: models, sessions, setup and tool questions
      ErrorView.roc     what went wrong
      View.roc          the rest: start-up, /help and what the commands say
      Style.roc         how it all looks: accent, glyphs, block, heading, alignment
      Ansi.roc          escape codes
  adapters/             effects only
    HttpTransport.roc   client: a Transport.Client that adds static headers
    EnvFile.roc         load! and save: the process environment over .env, Env.Save
    Files.roc           port: Tools.Files, with walk!, delete! and move!
    Shell.roc           detect!: Tools.Shell; bounded head and tail output
    Clock.roc           port: Session.Clock
    Random.roc          port: Session.Random, with basic-cli's OS entropy
    Project.roc         port: Session.Project, the project folder and OS
    ConfigFile.roc      load! and save: Config.Save
    TranscriptStore.roc port: Transcript.Store, with basic-cli's Sqlite and sessions.db
lint/                   the house rules a machine can check: `task lint`
  main.roc              read every .roc file, print the problems
  Lint.roc              the checks, pure
```

`bench/` has its own [README](../bench/README.md).

## Ports and boundaries

- A **port** is a record of effects, declared by the inner module that owns
  them: `Transport.Client`, `Tools.Files`, `Tools.Shell`, `Session.Clock`,
  `Session.Random`, `Session.Project` (values read once), `Config.Save`,
  `Env.Save`, `Transcript.Store`. Ports stay tiny; the logic around them is
  pure and tested.
- Its **adapter** lives in `adapters/` and exports it finished (`Files.port`),
  so `main.roc` only plugs them in. The app's ports are `Session.Ports`, one
  field each (`endpoint` bundles the URL, provider profile and client);
  `Config.Save`, `Env.Save` and `Transcript.Store` are passed beside it.
- `cli/` talks to the core only through `Session` and `Server` (plus `llm/`
  and `agent/` types for display). It decides only the order: which port to call
  and when to print. A rule lives in the core, pure and tested. Progress comes as
  `Session.AskEvent` and `Server.WaitEvent`.
- What a run remembers is in one `State`, never in a loose `var` of the loop. A
  command takes it and returns the next one, or the same when nothing changed.
  Only the transitions in `State` build a new one, so the values that must agree
  are tested there.
- The modules in `views/` are pure, and the only ones that turn state and errors
  into text. A command names an outcome, a view words it; the command table in
  `Input` is the one exception.

## The words

One word per idea, in code, comments and docs.

| Word              | Means                                                                          | Lives in                                   |
| ----------------- | ------------------------------------------------------------------------------ | ------------------------------------------ |
| `Conversation`    | the history, provider and model, "always" tools, read paths, start time, permissions, instructions | `Session`                                  |
| `Transcript`      | the saved form of a conversation: messages, metadata, title, summary           | `Transcript`                               |
| `Turn`            | one prompt through to its final answer                                         | `Agent`                                    |
| `Step`            | one model call inside a turn; never "round"                                    | `Agent`                                    |
| `Call`            | one tool call the model asked for                                              | `llm/Chat`                                 |
| `Action`          | a checked call, ready to run or approve                                        | `Tools`                                    |
| `Approval`        | the user's answer to an action: allow, always, deny, stop                      | `Tools`                                    |
| `Outcome`         | what an adapter returns for a tool                                             | `tools/*`                                  |
| `result` / `note` | text for the model / a few words for the user; together `Done`                 | `tools/*`, `Tools`                         |
| `Event`           | something shown while it happens                                               | `Session`, `Server`, `Tools`, `llm/Chat`   |
| `Command`         | what the user can do, as a tool is what the model can do                       | `cli/Input`, `cli/commands/`               |
| `Answer`          | what came back from a question: a choice, Enter or Ctrl+C                      | `cli/Pick`                                 |
| `Provider`        | a named server profile: URLs, auth, capabilities, session field                | `llm/Provider`                             |
| `State`           | everything that can change while nido runs, each fact once                     | `cli/State`                                |
| `World`           | what a run keeps unchanged: where settings, keys and conversations are saved   | `cli/State`                                |
| `Open`            | the open conversation, its session number and its place                        | `cli/State`                                |
| `Here` / `Away`   | the open conversation is on the active endpoint / a resume could not reach its own, so nothing is sent | `cli/State`        |
| `Active`          | the endpoint and model in use                                                  | `Session`                                  |
| `Profile`         | the fields of one provider; `Provider.all` has the three                       | `llm/Provider`                             |
| `Configured`      | the provider, URL and key variable in `nido.conf`, against the `Active` ones    | `llm/Provider`                             |
| `Target`          | a provider ready to connect to: its URL and headers, the key included          | `llm/Provider`                             |
| `Default`         | the provider, URL, key variable and model in `nido.conf`; `/new` goes back to it | `cli/State`                              |
| `Endpoint`        | where requests go: URL, provider, client                                        | `Llm`                                      |
| `Env`             | the name/value map loaded from the process and `.env`                          | `config/Env`                               |
| session number    | the row of a saved conversation, what `/resume` shows                          | `State.Open.saved`                         |
| `session id`      | nido's stable `ses_` id for one conversation, sent as the provider's session field | `Session`                               |
| `Port`            | a record of effects declared inside                                            | owning module                              |
| Adapter           | the implementation of a port                                                   | `adapters/`                                |
| `View`            | text for the human                                                             | `cli/views/`                               |

Naming:

- nouns for data, verbs for functions, `!` on every effect
- past tense for finished events (`Started`, `Finished`, `Loaded`), `-ing` for
  ongoing ones (`Loading`, `Running`)
- a type for every shape used twice (`Tools.Approval`, `Tools.Done`)
- units in field names: `_ms`, `_lines`
- a `Bool` for a yes or no, a tag when there is a third or named case

Errors are tags named for what failed (`TransportErr(Str)`, `BadStatus(U16,
Str)`, `LoadFailed(Str)`), each carrying what its message needs: the line, the
URL, the name. `ErrorView.error` is the only place they become text.

A value that may be absent is `Try(a, [Reason])`, the tag saying why:
`Try(Str, [Unset])`, `Try(U64, [Unknown])`, `Try(Chat.Timings, [NoTimings])`.

## The voice

Every string nido prints follows one voice; [behavior.md](behavior.md) holds
each one verbatim.

- **Status** while something happens: a lowercase fragment, no period, `…`
  while it is still going on, `·` between parts: `◌ waiting…`,
  `◌ loading qwen… 12s`, `◌ allow?`.
- **Outcomes and errors**: a sentence saying what happened or what to do next:
  `Connected to http://…`, `Tools saved in nido.conf.`,
  `Start llama-server, or change url in nido.conf.`
- What **failed** is worded in `ErrorView` and goes to stderr, through
  `Print.error!` or `Print.error_line!`. A note about what the user typed
  (`No saved session #12.`) is not a failure and goes to stdout.
- **Tools** speak in verbs: read, list, write, edit, run.
- Never an exclamation mark, never an apology, never personality for its own
  sake.

The user's words (`purpose`, `verb`, `doing`, `note`) and the model's
(`definition`, `result`) never mix. Text for the model is short imperative
sentences, one rule each, written as a list (`Tool.sentences`); a tool result
is always a sentence, never empty.

**Spacing.** Every printed block (reasoning, answer, a step's tool calls, the
usage line, a message, the prompt) starts with one blank line and ends at the
start of a line; nothing adds a blank line after itself. Messages go through
`Print.block!(text)`; `View.prompt` brings its own blank line. Lines that belong
together stay together: the tool calls of one step, a preview and its
question, a command and its last lines. A status line (`◌ waiting…`,
`◌ loading…`) stands where the next block's first line goes, so what replaces
it adds no blank line; a turn that ends without text erases the status line
and moves up one line (`Ansi.up`).

**Glyphs.** The prompt is `› `. The agent's activity sits at the left edge:
a call starts with `▸` in the accent color, its output sits after a dim `│`
rail (`Style.rail`), busy statuses and approval prompts start with `◌`, a
finished thought with `◇`, the usage footer with `└─`, and the current row
of a picker or setup list is `▸` and bold.

## Ctrl+C

Each word is a layer:

- `Interrupted`: a blocking call was cut (`Transport`, `Clock`, `Read.line!`, `Sqlite`).
- `Agent.Ending.Interrupted`: the turn ended with what it had.
- `Stop` / `Stopped`: one tool call was cut (`Approve`, `Tools.perform!`).
- `Left`: a question was left (`Pick.Answer`); its caller says what that means.
- `Cancelled`: a dialog was left as it was.
- `Quit`: the program ends.
- `Failed`: the error was printed; nothing changes.
- `Unchanged`: nothing was picked, and the reason was printed.

A Ctrl+C is acknowledged (`Signal.poll!()`) right where `Interrupted` is
noticed, nowhere else.

## A module's shape

1. imports
2. `##` one sentence: what the module is for, and so what it is not
3. the export block `Name :: [].{`: data first, then the operations in the
   order a caller meets them, each with its `##` contract
4. private helpers in order of first use
5. `# Tests` in the order of the definitions they test, test helpers included

- Export only what other modules use, and the types in those signatures.
- A module is one noun. When its functions serve several, it is a drawer.
- Same things look the same: tools export the same names in the same order, commands
  export `run!`. Commands keep the order of `/help` everywhere.
- A function decides, does or says; one that needs all three only orders them. A rule,
  or an agreement two values must keep, is a pure function with `expect`s.
- One state, one type: values that must agree are one value, and a `Bool` never repeats
  what other fields imply.
- The happy path stays at the left edge, a blank line follows a guard, and names are
  written out unless they live for three lines.
- `##` documents the definition below it, in one or two lines that say what the
  name doesn't. `#` is a note inside a body, only for a surprise or an
  invariant a reader could not guess, never narrating the next line.
- In `cli/`, only `Print` writes to stdout and stderr, cursor moves included.
- A function fits on a screen: at most 50 lines. Two paragraphs with a comment
  between them are usually two functions.
- Lines stay within 100 columns, a tab counting as 4; only package URLs may
  pass. `roc fmt` keeps function types on one line, so a long one gets a name
  (`Llm.OnEvent`).
- A record type with three or more fields goes one field per line, and so does
  a record value that doesn't fit on one line. Test fixtures may be long.
- Pure functions are tested with `expect`. An `expect` can't call an effectful
  function, not even with a fake port.

`task lint` (part of `task check`) checks what a machine can, in `src/`, `lint/` and
`bench/`: that the tree above and the files name the same modules, the rings and
pure imports, that only `Print` writes in `cli/`, that `ErrorView`'s words go to
stderr, line width, function length, one-line record types, the module's `##`
doc and retired words like "round". The rest of this page is for the reader.

## Adding a tool

A tool is its own module in `agent/tools/` (`tool : Tool.Spec`, `parse`,
`result`, `note`, all pure) with an entry in `Tools.all`. `Tool.define` writes
the JSON definition the model gets. The config key,
`/tools`, the definitions and the verbs follow from that. Then it gets a case
in `Tools.Action`, a branch each in `Tools.prepare!`, `Tools.perform!` and
`Tools.spec` (and in `ToolView` for `doing` and `preview`), and its port
function in `Tools.Files`. That is six places by design: `Action` is a tag
union, so every tool is checked wherever actions are handled.

Paths stay inside the project and use `/`: no `..`, absolute paths, `~` or
drive letters (`ProjectPath.check`), and `Tools.Files` refuses symlinks or
junctions that resolve outside it. Tools that change files also use
`ProjectPath.check_writable`; the root `.env` is as off-limits as `nido.conf`, and
walks skip any `.env`.

## Adding a command

A command is its own module in `cli/commands/`, named verb first. It exports
`run!`, which takes the state (and the `World`, if it saves) and returns the
next one; cancelled or failed, it says why and returns the state it got. Then it
gets a tag in `Input.Command`, a row in `Input.commands`, which both the parser
and `/help` read, and a branch in `Repl.run!`. If it changes what a run
remembers, name that change in `State`.

## Decisions

- **A CLI, not a TUI.** Append-only output styled with ANSI codes. No
  redrawing, panes or TUI library; the only cursor moves are replacing the
  status line, moving up one line (also to clear an answered prompt), and
  moving up one line when a status goes unused.
- **Everything by hand.** No SDK: nido does the tool loop, SSE parsing and
  joining of streamed tool calls itself.
- **Keep the core pure.** Request building, response decoding, the tool loop's
  decisions and all printed text are pure and tested.
- **Use basic-cli.** A custom platform only if basic-cli lacks something
  concrete (e.g. sandboxing).
- **Local models, small to large.** Prompts and tool descriptions are short
  imperative lines, one rule each, so small models cope. The real target is
  bigger models on a separate machine over the network, so a feature isn't
  ruled out only because tiny models can't handle it.
- **llama.cpp and OpenCode, for now.** `llm/` is a plain OpenAI-compatible
  baseline (optional `status`, `stream_options.include_usage`, both reasoning
  field names, an optional API key); `Provider` presets add URLs, auth,
  session fields and capabilities, and llama.cpp's extras (loading, progress,
  timings, context size) stay gated by its profile. Other engines (vLLM,
  Ollama, LM Studio, ...) may come later as presets.
- **Parse tolerantly, send by capability.** Decoding accepts any mix of fields from any
  server. Only what nido sends or does (progress, usage, loading, waiting, the session
  id) depends on the profile, and always on a field, never on the provider's name.
- **A conversation never moves silently.** Provider and model belong to it. Changing them
  is explicit and names the host it is sent to, since the whole history goes there;
  nothing falls back to another server.
- **Keep the start of a request stable.** Servers cache a matching prefix, so the system
  prompt is built once per conversation, the tools keep their order and the history is
  only appended to. No current time or request id goes in. Resuming keeps the stored
  prompt and session id for the same reason; `/tools` and `/new` start over on purpose.
- **Never retry a generation.** It may cost money. Only the model list is asked again.
- **Zen and Go are two presets.** They share a key, but have their own URLs and models.
  A hosted server that doesn't answer is a wrong URL or key, so only llama.cpp is waited
  for.
- **Sessions in SQLite.** Each conversation is saved to `sessions.db` in the
  project root through `Transcript.Store`; SQLite stays in the adapter. A save is one
  transaction that writes the row and replaces its messages, so a changed system prompt
  or an interrupted turn needs no bookkeeping. A database from a newer nido is refused.
- **What is not planned** is in [roadmap.md](roadmap.md).
