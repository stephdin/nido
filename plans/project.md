# Plan: project context

The system prompt tells the model only the time and the shell. This plan adds
where it is: the OS, the project folder and the project's `AGENTS.md`. It is
roadmap item 4.

Read `docs/architecture.md` and `docs/behavior.md` before changing what the
model or user sees; each step updates their strings.

## Principles

- **One place reads the world.** `Session.Project` holds the folder and OS,
  picked once at start like the shell; `adapters/Project.roc` builds it.
- **The prompt stays pure.** `Prompt` turns a `Context` record into the system
  message and bounds `AGENTS.md`; `Session` only supplies values.
- **Whole file when it fits; never silently cut.** `AGENTS.md` goes into the
  system prompt in full up to `max_instructions_chars` (32,000 characters, like
  one `read_file` page). Over it, the model gets a cut note and the user sees a
  warning. A file never grows without bound.
- **Read through the files port.** `AGENTS.md` goes through
  `Tools.Files.read_file!`, so it obeys the project path rules and symlink
  checks; a missing, empty, unreadable or non-UTF-8 file is left out silently.
- **Quiet otherwise.** The title keeps showing the folder; nothing else
  changes on screen unless `AGENTS.md` is cut. No `nido.conf` key in v1.
- **Root only.** Only `AGENTS.md` in the project root; no parent folders, no
  `CLAUDE.md`, no nested files.

## What the prompt says

`src/agent/system.md` becomes:

```
You are nido, a coding assistant in a terminal.
Answer briefly and directly.
Use plain text. Use Markdown only for code blocks.
Say so when you don't know something.
Reply in the language the user writes in.
The operating system is {os}.
Commands run in {shell}.
The project folder is {folder}.
The conversation started at {now} (UTC).
```

- `{os}` is `Windows`, `macOS` or `Linux` from `System.target!().os()`.
- `{folder}` is `Env.cwd!()` as `Path.display` prints it; `.` if the cwd
  cannot be read (same fallback the title uses now).
- The `Commands run in {shell}.` line is still left out when `run_command` is
  denied; the OS and folder lines stay.
- `{shell}`, `{os}`, `{folder}` and `{now}` are replaced in the template
  before `AGENTS.md` is appended, so text in `AGENTS.md` is never
  interpolated.

## `AGENTS.md`

- Read from `AGENTS.md` relative to the project root with
  `(active.ports.files.read_file!)("AGENTS.md")` when a conversation starts
  (`Session.new_conversation!`) and again on `/new`. `/tools` rebuilds the
  prompt with the instructions the conversation already has; `/model` and
  `/setup` keep the conversation and its instructions.
- `Prompt.fit_instructions : Str -> Try(Instructions, [Missing])`: trims the
  text; empty or whitespace-only is `Missing`. The whole trimmed text is kept
  when it fits in `max_instructions_chars` (32,000 Unicode characters, the same
  cap as one `read_file` page). Over it, the text is cut at the last line
  boundary before the limit (or at 32,000 characters if the first line is
  longer) and ends with a note on its own line:
  `[AGENTS.md is longer; the rest is cut.]`
  `Instructions` is `{ text : Str, shown_chars : U64, total_chars : U64 }`;
  it was cut when `shown_chars < total_chars`.
- If present, the prompt ends after a blank line with:

  ```
  Follow the project instructions in AGENTS.md:
  <fitted text>
  ```

  Without instructions, the prompt is just the template.

- A cut is never silent for the user either: at start-up and after `/new`,
  when the conversation's instructions were cut, `Repl` prints a dim message
  block after the title:
  `AGENTS.md is 52000 characters; the model got the first 31800. Shorten it to send the rest.`
  (the real numbers are `total_chars` and `shown_chars`). No line is printed
  when the file fits or is missing.
- Reading it for the prompt is not a tool call: it does not add a path to
  `Conversation.read` and does not show a `▸ reading` line.

## `/context`

- A new slash command prints a view of what the model is given, in one block:
  1. the current system prompt, exactly as the model gets it: the rules, OS,
     shell, project folder, start time and the fitted `AGENTS.md` (with its cut
     note if it was cut);
  2. the tools offered to the model, by name in `Tools.all` order (denied tools
     are left out);
  3. the history's message counts by role (`system`, `user`, `assistant`,
     `tool`).

  It changes nothing and sends no request.

- The block is:

  ```
  context

  system prompt
  <text>

  tools (9)
  read_file, list_dir, grep, find_path, write_file, edit_file, delete_path, move_path, run_command

  messages (12)
  1 system · 4 user · 5 assistant · 2 tool
  ```

  A section with no entries (`tools (0)`) has no list line. Zero counts still
  show the role, like `0 tool`.

- `Input.Command` gains `Context`, parsed from `/context` (a line with a space
  stays a message, like every other command). `Repl` handles it.
- `Session.prompt_text : List(Chat.Message) -> Try(Str, [Missing])` returns
  the first `System` message's text. `Tools.offered : Permissions ->
List(Tool.Spec)` returns the tools not denied (`definitions` uses it too).
  `View.context` renders the block; it is pure and tested.
- The conversation is already on screen, and tool definitions are the raw JSON
  in the request's `tools` field; `/context` summarizes them rather than
  dumping them. A raw request or token breakdown can come with context
  management (item 5).
- `View.help` gains a `/context` row; the existing 10-character name column
  still fits.

## Sources and flow

- `Session.Project` is `{ folder : Str, os : Str }`, added to
  `Session.Ports` as `project : Project`.
- `adapters/Project.roc` builds it: `Env.cwd!()` + `Path.display` for the
  folder (`.` on `CwdUnavailable`), `System.target!().os()` mapped to
  `Windows` / `macOS` / `Linux`.
- `main.roc` plugs `Project.port!()` into the ports. `Repl` uses
  `$active.ports.project.folder` for the title and drops its own `Env.cwd!`
  code, so the folder is resolved once.
- `Conversation` gains `instructions : Try(Prompt.Instructions, [Missing])`.
  `Session.system_prompt` builds a `Prompt.Context` from `started`, the shell
  permission, `active.ports.project` and the conversation's instructions.
- `Prompt.Context` is:

  ```
  { now : Str, os : Str, folder : Str, shell : Try(Str, [NoCommands]), instructions : Try(Prompt.Instructions, [Missing]) }
  ```

  `Prompt.system_message : Context -> Chat.Message` and `Prompt.system :
Context -> Str` replace the positional `(now, shell)` arguments.

- `Tool` gains `char_count` and `take_chars` moved from `ReadFile` (same
  behaviour, same tests), so `Prompt` cuts at Unicode characters.

## Architecture and docs

- New `adapters/Project.roc` (`Session.Project`); update
  `docs/architecture.md` modules, ports and the `Conversation` row.
- `Prompt.roc`/`system.md`: new `Context`, `fit_instructions`, tests.
- `Session.roc`: `Project`, `instructions`, prompt assembly.
- `main.roc`: wire `Project.port!()`; `Repl.roc`: use the port's folder,
  print the cut warning and handle `/context`; `View.roc`: `instructions_cut`
  text and `context` view; `Input.roc`: the new command.
- `Session.roc`: `prompt_text` for `/context`; `Tools.roc`: `offered`.
- `docs/behavior.md`: "A turn" names the new prompt lines; add "Project
  instructions" with the exact heading, cap, cut note and user warning; mention
  `/new` re-reads, `/tools` keeps them, and missing/unreadable files are
  skipped; add `/context` to the slash commands with its block format.
- `docs/roadmap.md`: mark item 4 planned here (done once the code lands).
- `docs/roc-0.1.md` if the `System.target!().os()` tags or `Path.display`
  need a note (they are already used in `adapters/Shell.roc` and `Repl.roc`).

## Tests

- `Prompt`:
  - full prompt with OS, shell, folder and time;
  - `NoCommands` drops only the shell line;
  - no instructions -> no heading; instructions -> heading + text;
  - `{now}` inside `AGENTS.md` stays literal;
  - `fit_instructions`: trims, empty/whitespace -> `Missing`, short text
    unchanged, long text cut at a line boundary with the note, a single long
    line cut at 32,000 characters, Unicode characters not split, and
    `shown_chars` / `total_chars` match the cut.
- `View`: `instructions_cut` with and without numbers; `context` with prompt,
  tools and message counts (including zero counts and no tools); `/help`
  includes `/context`.
- `Input`: `/context` parses as `Context`, and `/context x` stays a message.
- `Session.prompt_text`: returns the first `System` message and is `Missing`
  without one.
- `Tools.offered`: denied tools are left out and order follows `Tools.all`.
- `Tool`: the moved `char_count`/`take_chars` expects.
- `ReadFile`: existing tests still pass unchanged.
- No effectful tests; `adapters/Project.roc` stays a small match.

## Order

1. Move `char_count`/`take_chars` to `Tool`; extend `Prompt` and `system.md`
   with `Context`, `fit_instructions` and expects.
2. Add `Session.Project`, `adapters/Project.roc`, wire `main.roc`, and use
   `project.folder` in `Repl`.
3. Read `AGENTS.md` in `Session.new_conversation!`, store it on
   `Conversation`, pass it through `system_prompt`/`with_permissions`, and
   show the cut warning in `Repl`.
4. Add `/context`: `Input.Command`, `Session.prompt_text`, `Tools.offered`,
   `View.context`, `Repl`, `View.help` and tests.
5. Update `docs/behavior.md`, `docs/architecture.md`, `docs/roadmap.md`;
   run `task fmt`, `task check`, `task test`.

## Open / later

- Configurable instruction files or a size limit in `nido.conf`; parent
  folder lookup; nested `AGENTS.md` per folder; `CLAUDE.md` compatibility.
- A dim start-up line saying `AGENTS.md` was loaded; extend `/context` with
  raw tool definitions, token usage and free context in item 5.
- Re-read `AGENTS.md` on `/tools` too, if real use shows edits mid-session.
- Context management (roadmap item 5) will need to account for the system
  prompt's size, including `AGENTS.md`, and can tune the cap to the model's
  context size.
