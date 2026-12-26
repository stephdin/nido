# Behavior

What nido does, string by string. Read before changing user-facing behavior,
and change it with the code. How the strings are written is in
[architecture.md](architecture.md#the-voice).

Everywhere:

- Errors, and warnings about something that failed, go to stderr. Everything
  else goes to stdout, notes like `No saved session #12.` and the `AGENTS.md`
  length warning included.
- At a numbered question, a line that is not one of the answers, or not UTF-8,
  prints dim `Type one of the numbers above.` and asks again.
- In a list, the current row has `▸` and is bold.

## Start-up

1. nido reads `nido.conf`; without one, [the setup](#first-start) runs first.
2. `nido · connecting to <host>…` (dim) shows until `/models` answers.
3. The preferred model (`model` in `nido.conf`) is used if the server lists it:
   right away if loaded, else after loading or waiting for it
   (`◌ loading <name>… 12s`, a check every second). Without one, or if it's
   gone, [the picker](#picking-a-model) asks.
4. `nido · <provider label> · <model>`, the folder (dim) and a hint to `/help`.

- If no server answers, nido says so and waits
  (`◌ waiting for the server… 14s`, a check after each 1 s pause), then clears
  the screen. Ctrl+C opens the setup, so the provider or URL can change; Ctrl+C
  there quits. A provider that is not waited for (OpenCode) reports the error at
  once instead.
- The terminal window is titled `nido · <provider label> · <model> — <folder>`.
- If `sessions.db` cannot be used, a dim block `Sessions are off: <reason>`
  follows the title (after any `AGENTS.md` warning).

## First start

Without `nido.conf`, a setup asks at a `setup › ` prompt:

1. The provider: `llama.cpp`, `OpenCode Zen` or `OpenCode Go`.
2. For `llama.cpp`, the `llama.cpp server URL`. Enter keeps the current one. Gaps
   are filled (`127.0.0.1:9931` → `http://127.0.0.1:9931/v1`) and a trailing slash
   dropped. It is checked right away, waiting while no server answers; an error or
   Ctrl+C while waiting asks again. OpenCode uses its built-in URL and asks for
   none.
3. For OpenCode, [the API key](#api-keys), if it is not known yet.
4. Statistics, then thinking.

It writes `nido.conf` from `Config.template`, with the answers and the default
permissions, only after every question is answered. Ctrl+C or Ctrl+D quits and
writes nothing.

## Picking a model

A numbered list at a `model › ` prompt, in the server's order:

- A model is shown by its first alias, else its id; a loaded one with dim `loaded`.
- Entries advertising another type than chat are left out.
- A model without a status shows no status word. Neither does OpenCode Go's string
  status (like `beta`), which is not llama.cpp's load state.
- Picking loads the model, saves it as preferred (see [`/model`](#model) for the
  exception) and updates the window title.
- At start-up, a failed load prints the error and shows the picker again.
- nido never unloads models; the router evicts when full.

## A turn

Each line that is not a command goes to the model, with the full history. The
answer is streamed, and the model may call tools for at most `Agent.max_steps`
(128) steps.

The system prompt (`Prompt.system`) has:

- the fixed rules in `Prompt`
- the OS: `The operating system is Windows.`
- the shell: `Commands run in bash on Windows.`; left out without `run_command`
- the folder: `The project folder is <folder>.`
- the UTC time the conversation started:
  `The conversation started at 2026-12-15T09:30:00Z (UTC).`
- the [project instructions](#project-instructions), when there are any

### While the model answers

Until text shows, a status line says what the server does, `◌` and the lead in
the accent color, the rest dim:

- `◌ waiting…`
- `◌ reading prompt · ██████░░░░ 61%`, the 10-cell bar filled in the accent color
- `◌ thinking…`
- `◌ writing a tool call · write_file · 3.2 kB`

Then:

- **Reasoning** streams dimmed. With `thinking = collapsed`, one status line per
  step counts (`◌ thinking for 2s · 340 tokens`) and becomes
  `◇ thought for 12s · 340 tokens` when the answer starts or the step ends.
- **A call that runs without asking** prints one line, the arrow and verb in the
  accent color, with a dim note when done: `▸ reading <path>  2 lines`.
- **A call that can't run** goes back to the model and shows as `▸ write <path>`
  with the message dimmed after the rail (`│ `) on the next line.

### The footer

After the answer, unless `statistics = no`, a dim line sums up the turn:

`└─ 1.7k in (200 cached) · 262 out · 14.7 tok/s · 58s · $0.0123 · ctx █░░░░░░░░░ 2% of 32.8k`

- all input read, with the cached part in parentheses
- tokens generated
- generation speed; left out when the server reports no duration
- the turn's time
- the turn's reported cost, rounded to 4 decimals; `list` when Go reports a zero
  charge and a list cost; left out when none is reported
- context in use of the model's context size, with a 10-cell bar

### Ctrl+C

- **During an answer** it stops the answer (dim `Interrupted.`). The history keeps
  the turn up to there, ending in an assistant message with the answer so far and
  `[Interrupted by the user]` (`Agent.interrupted`).
- **While a command runs** it also kills the command and what it started.
- **At `allow?` or `why deny?`** it stops the turn, as Ctrl+D does.
- **At the prompt** it exits quietly, like `/exit` and Ctrl+D.
- **At a command's question** it leaves things as they were, as Ctrl+D does.

## Commands

Unknown slash commands print a note instead of going to the model.

### /new

Starts a new, unsaved session on the configured default.

- Resets the history to the system prompt (reading `AGENTS.md` again), and forgets
  "always" and the read paths.
- Clears the screen and shows the title again, the window title too.
- If the provider and model in `nido.conf` are not the active ones, it connects
  there once without waiting, then loads the preferred model (the picker if it is
  gone).
- If that provider can't be reached or lacks its key, it prints the error and dim
  `Could not reach the configured provider. Still using the current one.`, and the
  endpoint and conversation stay.
- It does not rewrite `nido.conf`.

### /model

Shows [the picker](#picking-a-model) for the active provider and keeps the
conversation.

- Enter, Ctrl+C or Ctrl+D keep the current model (dim `Model unchanged.`).
- Picking the current model prints dim `Already using <model>.`
- Ctrl+C while loading stops waiting and keeps the old model.
- The model is saved as preferred only when the active provider and URL are the
  ones in `nido.conf`; after a `/resume` onto another provider, the file and
  `/new`'s default stay as they are.
- After a failed `/resume`, picking any model, the current one too, moves the
  conversation to the active provider and prints the `Switched to …` line with its
  destination.

### /provider

Switches provider and model without restarting, and never waits for a server.

1. The provider: the three presets. No URL question: the configured provider keeps
   its URL, another preset takes its built-in one.
2. [The API key](#api-keys), if it is required and not known yet.
3. A model there, from the picker, which is then loaded.

- Nothing is saved until a model is chosen. Enter at the provider question keeps the
  active one; Ctrl+C or Ctrl+D at a question print dim `Provider unchanged.` and
  leave provider, model, `nido.conf` and `.env` untouched.
- Picking the active provider prints dim `Already using <label>.`, except after a
  failed `/resume`: then it goes on to the model picker like any other.
- A failure prints the error and returns to the prompt.
- On success it prints
  `Switched to <label> · <model>. The conversation will now be sent to <host>.` and
  the window title follows. The conversation and its session id stay.

### /setup

Asks what [the first start](#first-start) asks, and applies it at once.

- On the same provider and URL, the current model stays. On another, it stays if
  that server lists it, else the picker shows.
- The conversation goes on there, and the window title follows. A provider change
  prints
  `Switched to <label> · <model>. The conversation will now be sent to <host>.`
- The configured provider keeps its URL and key variable; another one takes its
  built-in URL and default variable.
- Ctrl+C or Ctrl+D cancel without saving (dim `Settings unchanged.`).

### /tools

Asks for each tool in turn at a `tools › ` prompt: `allow`, `ask` or `deny`.

- Enter keeps the current value; Ctrl+C or Ctrl+D cancel (dim `Tools unchanged.`).
- The answers are saved to `nido.conf` and apply from the next message.
- The conversation stays: `Session.with_permissions` rebuilds the system prompt with
  the original start time and instructions, forgets "always" and keeps the read
  paths.
- A denied tool is left out of the tool list. A call to it anyway gets
  "This tool is turned off."

### /context

Prints what the model is given, in one block. It sends no request and changes
nothing.

```
context

system prompt
<text>

tools (9)
read_file, list_dir, grep, find_path, write_file, edit_file, delete_path, move_path, run_command

messages (12)
1 system · 4 user · 5 assistant · 2 tool
```

- The system prompt is exactly what the model gets, with the fitted `AGENTS.md` and
  its cut note when cut.
- Tools are named in `Tools.all` order, without the denied ones. `tools (0)` has no
  list line.
- Messages are counted by role, `0` included.

### /resume

`/resume` prints the last 10 sessions, newest first, under a `sessions` heading:

`▸ 12  Fix the parser bug · 14 messages · 2m ago · lfm3-1.7b`

- The current session has `▸`, its id and title bold; the rest is dim.
- Times are `just now`, `<n>m ago`, `<n>h ago` or `<n>d ago`; counts are `1 message`
  or `<n> messages`.
- Without any, it prints dim `No saved sessions yet.`
- A dim hint, `Pick a session by id, or press Enter to keep the current session.`,
  and a `sessions › ` prompt follow. Enter, Ctrl+C or Ctrl+D keep the session (dim
  `Session unchanged.`).
- `/resume <id>` loads that session directly. A missing one prints dim
  `No saved session #<id>.`
- A failed read prints dim `Sessions could not be read: <reason>`.

**Resuming** clears the screen, shows the title, then:

- `Resumed #12 · <title> · <n> messages.`
- a dim line naming the destination, like `127.0.0.1:9931`:
  `Conversation resumed · <provider label> · <model> · <host>`

It switches to the provider and model the session was saved on. The URL and key
variable come from `nido.conf` when that is the configured provider, else they are
the preset's. `/resume` never rewrites `nido.conf`.

It restores the messages, read paths, "always" tools, start time, instructions and
permissions. The stored system prompt is kept, so `/new` is still how a changed
`AGENTS.md` is picked up. Only if the permissions in `nido.conf` differ from the
stored ones do they win: the system prompt is rebuilt and "always" cleared.

**When it can't get there.** One quick model-list request, without waiting or
retries, confirms that the provider answers and lists the model. If it doesn't, the
error goes under the resumed line:

- no preset has the saved name:
  `This session was saved on <word>, which is not a known provider. Use /provider to switch.`
  (without the `Conversation resumed` line)
- the key is missing: [as everywhere](#api-keys)
- the server does not answer: its error
- the model is gone:
  `The server no longer lists <model>. Use /model to pick another.`

The conversation then stays loaded on its saved provider and model, and the active
endpoint does not change. There is no fallback. A message sends nothing and prints
`This conversation is on <label> · <model>. Use /provider or /model to switch.`
until one of these works:

- `/model` or `/provider`, the active one included, moves the conversation there.
- `/setup` moves it to another provider or URL. With the same ones, the conversation
  is ready again if it was saved on the active provider and model and the server
  lists that model.

### /help and /exit

`/help` lists commands and keys. `/exit` quits.

## Sessions

Each conversation is saved to `sessions.db` (SQLite) in the project root.

- **When:** a row is created with the first user message, so opening nido or `/new`
  writes nothing. It is saved after every turn, interrupted ones included, and, once
  it has a row, after `/tools`, `/model`, `/provider` and `/setup`. A failed request
  changes nothing and writes nothing.
- **What:** the messages, "always" tools, read paths, start time, permissions, fitted
  instructions, session id, provider, model and folder.
- **Title:** the first line of the first user message, trimmed and shortened around 60
  bytes with `…`, or `New session` when there is no user text.
- **Session id:** one stable `ses_<16 lowercase hex digits>` per conversation, sent
  where the provider asks for it (`x-opencode-session` for OpenCode; llama.cpp gets
  none). Resuming keeps it; a stored conversation without one gets a fresh id.
- **Failures** never break a turn: dim `Sessions could not be saved: <reason>` is
  printed once per run and the chat continues. Ctrl+C during a database call is
  acknowledged there, reported as `interrupted`, and the conversation in memory stays.
- `sessions.db` and its `-wal` and `-shm` files are gitignored and protected from tool
  writes.

## Project instructions

At start-up and on `/new`, a conversation starts by reading `AGENTS.md` from the
project root, under the same path rules as the tools.

- A missing, empty, unreadable or non-UTF-8 file is left out silently.
- The read is not a tool call: it shows no `▸ reading` line and does not count as
  having read the file.
- The trimmed text goes into the system prompt after a blank line, under
  `Follow the project instructions in AGENTS.md:`. Placeholders are filled before it
  is added, so its text is never interpolated.
- It is sent whole up to 32,000 Unicode characters, the same cap as one `read_file`
  page. Over that, it is cut at the last line boundary before the cap (or at the cap
  when the first line is longer) and ends with
  `[AGENTS.md is longer; the rest is cut.]` on its own line. The user sees a dim block
  after the title:
  `AGENTS.md is 52000 characters; the model got the first 31800. Shorten it to send the rest.`
- `/tools`, `/model`, `/provider` and `/setup` keep the instructions the conversation
  has.

## Tools

- **Permissions:** `allow` runs without asking, `ask` [asks first](#approval), `deny`
  turns the tool off. `read_file`, `list_dir`, `grep` and `find_path` default to
  `allow`, the rest to `ask`.
- **Paths** stay inside the project and use `/`: no `..`, absolute paths, `~` or drive
  letters, and no symlink or junction that resolves outside.
- **Protected** from changes: `.git/`, `nido.conf`, the `sessions.db` files and the
  root `.env`. The root `.env` can't be read either
  (`Path not allowed: .env is nido's own environment.`); a nested one is not nido's.
  `run_command` can still read it, if the user approves the command.
- **Numbers** (`offset`, `start_line`, `end_line`) may be numeric strings. A missing or
  negative `offset` is 0.
- **Every result is bounded** and says what was cut and how to get the rest.

### read_file

`path`, optional `start_line` and `end_line` (1-based, inclusive).

- `start_line` defaults to 1 and is at least 1. `end_line` defaults to the last line and
  is at least `start_line`, so an end before the start still returns one line.
- Lines come back unnumbered with their `\n` or `\r\n` endings, so `old_text` can be
  copied from them. A final newline doesn't add a line.
- One call sends at most 300 lines, 2000 Unicode characters per line and 32,000 in
  total, stopping at a line boundary.
- A longer line ends with `... (line truncated to 2000 chars)`. The model is told that
  this is not file text and to use `run_command` for the full line.
- A cut page ends with `[Lines 301–600 of 1240. Read more with start_line: 601.]`; a
  last page has no note.
- Past the end: `File <path> has N lines. start_line M is past the end.` (`1 line` for
  one).
- **Shown:** `▸ reading <path>` with `12 lines`, `lines 301–600 of 1240` when cut,
  `empty` or `past the end`.

### list_dir

Optional `path` (`.` when missing or empty) and `offset`.

- One path per line, folders ending in `/`: folders first, then files, each
  alphabetical ignoring ASCII case.
- At most 200 entries; a cut page ends with
  `[Showing entries 1–200 of 850. Use offset: 200.]`
- Past the end: `Directory <path> has 850 entries. offset 900 is past the end.`
  (`1 entry` for one).
- **Shown:** `▸ listing <path>` (without the offset) with `9 entries` or `empty`.

### grep

A literal, case-sensitive `pattern`; optional `path` (default `.`), `include` glob and
`offset`.

- Searches UTF-8 text files, skipping `.git/`, any `.env`, unreadable or binary files
  and symlinks resolving outside the project.
- One `path:line: text` per matching line (1-based), long lines cut as in `read_file`.
- At most 50 matches; a cut page ends with
  `[Showing matches 1–50 of 312. Use offset: 50.]`
- Nothing found: `No matches for <pattern>.` Past the end:
  `Found 3 matches for <pattern>. offset 50 is past the end.`
- Failed: `Path not found: <path>.` or `Could not search <path>: <message>.`
- **Shown:** `▸ searching <pattern>` with `12 matches`, `no matches`, `not found` or
  `could not search: <message>`.

### find_path

A `pattern` glob over paths relative to the root, and an optional `offset`.

- `**` matches zero or more folders, `*` does not cross `/`, `?` is one character.
- Returns sorted file paths only (folders are for `list_dir`), skipping any `.env`.
- At most 50 files; a cut page ends with
  `[Showing files 1–50 of 312. Use offset: 50.]`
- Nothing found: `No files match <pattern>.` Past the end:
  `Found 3 files matching <pattern>. offset 50 is past the end.`
- Failed: `Could not find files: <message>.`
- **Shown:** `▸ finding <pattern>` with `3 files`, `no files` or the error.

### write_file and edit_file

`write_file` creates a file or replaces a whole one (`path`, `content`). `edit_file`
replaces `old_text` with `new_text` in one (`path`, optional `replace_all`).

- **Checked before asking.** A file that exists can only be changed after the model has
  read it in this conversation with `read_file`, any range:
  `Read <path> before changing it.` A new file needs no read.
- `old_text` must occur once, or any number of times with `replace_all`; `\r\n` matches
  as `\n`.
- Writes create missing folders; both keep a file's line endings.
- **Preview of a write:** `▸ write <path>  (new file, 12 lines)` or
  `(3 lines, replaces 40)`, then the first 10 lines numbered after the rail.
- **Preview of an edit:** `▸ edit <path>:<line>`, or `(5 places)` with `replace_all`,
  then the old lines red with `-` and the new ones green with `+`.
- **Shown when done:** `created · 2 lines`, `edited · 5 places`.

### delete_path

Deletes a file, or a folder and everything under it (`path`), but not the project root.
It confirms the path exists and counts what is there before asking.

- **Preview:** `▸ delete src/old.roc  (40 lines)`, or for a folder's direct entries
  `▸ delete src/old/  (12 files, 3 folders)`; `1 line`, `1 file` and `1 folder` for one.
- **Result:** `Deleted src/old.roc.` or `Deleted src/old/ (12 files, 3 folders).`
- Failed: `Path not found: <path>.` or `Could not delete <path>: <message>.`
- **Shown when done:** `deleted` or `could not delete: <message>`.

### move_path

Moves or renames a file or folder (`from`, `to`), creating missing folders.

- **Preview:** `▸ move src/a.roc → src/b.roc`
- **Result:** `Moved src/a.roc to src/b.roc.`
- Failed: `Path not found: <from>.`,
  `Path already exists: <to>. Choose a new path.`,
  `Cannot move <from> inside itself.` or
  `Could not move <from> to <to>: <message>.`
- **Shown when done:** `moved`.

### run_command

Runs a `command` in the shell found at start: Git for Windows' bash (at its install
paths only, since `bash` on PATH may be WSL's), else `cmd /c`; bash or sh elsewhere.

- **Preview:** `▸ run <command>`
- stdout and stderr come as one stream; stdin is empty.
- **While it runs:** `◌ running · 47s · <last output line>`. Then its last 5 lines show
  dimmed after the rail, plus `exit code 1` if not 0.
- Ctrl+C kills it, and the processes it started, and ends the turn. After
  `RunCommand.timeout_ms` (10 min) it is killed too.
- **Result:** the exit code, then the first 20 and last 80 lines of the output. nido
  keeps its first 64 KiB and last 256 KiB; where bytes were dropped,
  `[… N bytes cut …]` stands on its own line.

### Approval

After the preview, nido asks `◌ allow? [y] yes · [n] no · [a] always (this session)`,
the keys bold and accented. The answered line is erased; anything else asks again on
that line.

- `y` runs it; its note goes on its own line.
- `a` also allows that tool until `/new`.
- `n` asks `◌ why deny? (Enter to skip · sent to the model)`. The model gets
  "The user denied this: <reason>", or without one "The user denied this. Don't try it
  again; ask the user what to do instead." The reply's remaining calls are skipped: dim
  `▸ skipped write <path>`, and "Not run: the user denied an earlier call." for the
  model.

## Settings

### nido.conf

Written on first start and gitignored. Blank lines, `#` comments and `key = value`
(raw, trimmed); nested settings use dotted keys.

| Key                  | Values                                     | When missing                    |
| -------------------- | ------------------------------------------ | ------------------------------- |
| `provider`           | `llama.cpp`, `opencode-zen`, `opencode-go` | `llama.cpp`                     |
| `url`                | `http://…/v1`                              | an error                        |
| `model`              | the preferred model's id                   | the picker asks                 |
| `api_key_env`        | the variable holding the API key           | the provider's default variable |
| `display.statistics` | `yes`, `no`                                | `yes`                           |
| `display.thinking`   | `full`, `collapsed`                        | `full`                          |
| `tools.<tool>`       | `allow`, `ask`, `deny`                     | see [Tools](#tools)             |

- Reading is strict: a bad line, an unknown or repeated key, an empty `url`
  (`EmptyValue`) or a word not allowed (`BadValue`) is an error with the line number.
- nido rewrites only the lines a change needs, and only when a value changes:
  `/model` writes `model`; `/provider` writes `provider`, `url` and `model`; `/setup`
  writes `provider`, `url`, `display.*` and the active `model`; `/tools` writes
  `tools.*`.
- A provider change clears `api_key_env`, so the new one uses its default variable.
- For a custom OpenCode proxy, edit `url` here.

### API keys

Keys live in `.env` in the project root or in the environment, never in `nido.conf` or
`sessions.db`.

- **Reading `.env`:** blank lines and `#` comments are skipped, `export ` is optional,
  and `KEY=VALUE` is split at the first `=` and trimmed. Matching quotes around a value
  are dropped, and the last of duplicate names wins. A malformed line is an error with
  its line number. The process environment wins over the file.
- **Asking:** `/setup` and `/provider` ask only for a required key that is not known yet:
  `<provider label> API key (stored in .env as <VAR>)`. The key is visible while typing
  and its line is erased after Enter; an empty line asks again. Zen and Go share
  `OPENCODE_API_KEY`.
- **Saving:** only after the whole setup or switch succeeds. The variable's line is
  replaced or appended (quoted when needed); comments, order and line endings stay, and
  so do other keys. If it fails, nido prints `Could not save .env: <reason>` and keeps the
  key in memory until it quits.
- **Missing:** `OPENCODE_API_KEY is not set. Add it to .env or the environment.`
