# Features

What nido can do today, and what the docs mention as still missing or planned.
Exact user-facing strings are in [behavior.md](behavior.md); the module layout
is in [architecture.md](architecture.md).

## Available

### Models and server

- Talks to a local `llama.cpp` server through its OpenAI-compatible API:
  `/v1/models`, `/models/load`, streaming chat completions, tool calls,
  reasoning, prompt progress and timings. Responses are parsed tolerantly:
  OpenAI `usage` fills token and cost fields when llama.cpp `timings` is absent,
  both `reasoning_content` and `reasoning` are accepted, and OpenAI or
  OpenCode model lists work without status, aliases or `meta` fields.
  OpenCode Go's string model status (like `beta`) is not llama.cpp's load state
  and is ignored.
- Requests send `return_progress` and `stream_options.include_usage` only when
  the active provider profile enables them. OpenCode model lists keep only
  chat entries; loading and start-up retry happen only for providers that
  support them.
- The provider profiles include llama.cpp, OpenCode Zen and OpenCode Go; a chat
  request carries the conversation's stable `ses_` session id where the
  provider asks for one (OpenCode's `x-opencode-session` header).
- Shows live model state during start-up and `/model`: connecting, waiting for
  the server, loading with an elapsed counter, and reading the prompt with a
  progress bar (`return_progress`).
- Remembers the preferred model in `nido.conf`; if it is missing or none is
  configured, a picker lists the server's models in server order, marks the
  loaded one, shows the first alias or id, follows the current model and loads
  the chosen one.
- Streams reasoning and the answer. Status lines show waiting, reading the
  prompt, thinking, or streaming a tool call.
- Reasoning can be full or collapsed (`display.thinking = full|collapsed`); a
  collapsed step becomes one line with its time and token count.
- After an answer, the footer shows total input (with cached tokens in
  parentheses), generated tokens, generation speed when a duration is known,
  turn time, any reported turn cost (or `list` for a zero Go charge with a list
  cost) and context in use against the model's context size:
  `└─ 1.7k in (200 cached) · 262 out · 14.7 tok/s · 58s · $0.0123 · ctx █░░░░░░░░░ 2% of 32.8k`
  (`display.statistics = yes|no`).
- The terminal window title follows the provider, model and folder:
  `nido · <provider label> · <model> — <folder>`.
- nido never unloads models; the router evicts when full.

### Start-up, setup and commands

- Reads `nido.conf` at start. Without it, setup asks for the provider
  (`llama.cpp`, `OpenCode Zen`, `OpenCode Go`); `llama.cpp` asks for its server
  URL (normalizing `host:port` and checking the server, Ctrl+C asks again),
  while OpenCode presets use their built-in URL without asking. OpenCode asks
  for a required API key when the env lacks it (visible while typing, line
  erased after Enter). Then statistics and thinking follow. It writes
  `nido.conf` from the template with the answers and default permissions and
  saves a new key to `.env` only after the whole flow succeeds; Ctrl+C or
  Ctrl+D leaves both untouched. While start-up waits for a server, Ctrl+C
  opens setup so the provider can change without deleting `nido.conf`.
- `/help` lists commands and keys.
- `/new` resets the history to the system prompt (reading `AGENTS.md` again),
  forgets "always" allowances and read paths, clears the screen and keeps the
  window title in sync. It goes back to the configured default provider and
  model from `nido.conf` without rewriting it: when that endpoint is not active,
  it connects once without waiting and loads its preferred model (the picker if
  it is gone), and stays on the current endpoint if it cannot be reached.
- `/model` shows the picker within the active provider; Enter, Ctrl+C or
  Ctrl+D keep the current model. The conversation is kept and the choice is
  saved to `nido.conf`; Ctrl+C while loading keeps the old model, and a failed
  load prints the error and shows the picker again. A conversation resumed on
  another provider moves to the active one when a model is picked.
- `/provider` switches provider and model without restarting: it lists
  `llama.cpp`, OpenCode Zen and OpenCode Go (current marked), asks for a required
  key the env lacks (a key already in `.env`/the environment is reused silently;
  Zen and Go share `OPENCODE_API_KEY`), then picks a model there. Nothing is
  saved until a model is chosen; cancel leaves the provider, model, `nido.conf`
  and `.env` untouched. The conversation, history and session id stay, the
  destination host is announced, and `provider`, `url` and the model are saved
  to `nido.conf` (a provider change clears `api_key_env`). A failure prints the
  error and returns to the prompt; `/provider` never waits for a server.
- `/setup` asks the provider, for `llama.cpp` its server URL (Enter keeps the
  current URL), a required key when the env lacks it, statistics and thinking,
  and applies them at once. OpenCode presets ask no URL: they use their built-in
  URL, or the configured URL when it is the configured provider. A new URL or
  provider keeps the current model if that server lists it, else the picker
  shows; the conversation continues on the new provider and model, a provider
  change announces the destination and clears `api_key_env`, and shown settings
  and the active model are saved. Ctrl+C cancels without saving.
- `/tools` asks for each tool in turn (`allow`, `ask` or `deny`), saves the
  answers to `nido.conf` and applies them from the next message, keeping the
  conversation, start time and instructions while forgetting "always" and
  keeping read paths.
- `/context` prints one block showing the exact system prompt, the tools
  offered to the model in `Tools.all` order, and the message counts by role.
  It sends no request and changes nothing.
- `/exit` quits; Ctrl+C and Ctrl+D at the prompt quit too.
- Unknown slash commands print a note instead of going to the model.

### Prompt and project context

- The system prompt contains the rules, operating system, shell, project
  folder, UTC start time and the project's `AGENTS.md` instructions; without
  `run_command` the shell line is left out.
- `AGENTS.md` is read from the project root with the file path rules and
  symlink checks. A missing, empty, unreadable or non-UTF-8 file is skipped.
  The trimmed text is sent whole up to 32,000 Unicode characters (the same cap
  as one `read_file` page); over it, the text is cut at a line boundary with
  `[AGENTS.md is longer; the rest is cut.]` and the user gets a dim warning
  with the total and shown character counts.
- Reading `AGENTS.md` for the prompt is not a tool call and shows no
  `▸ reading` line. Placeholders in the prompt are filled before the
  instructions are appended, so text inside `AGENTS.md` is never interpolated.
- `/tools`, `/model`, `/provider` and `/setup` keep a conversation's
  instructions; `/new` reads `AGENTS.md` again.
- A turn runs at most 128 steps (`Agent.max_steps`).

### Sessions

- Every conversation is saved to `sessions.db` (SQLite) in the project root,
  gitignored and write-protected like `nido.conf`. A session row is created
  with the first user message, then updated after every turn (including
  interrupted ones) and after `/tools`, `/model`, `/provider` and `/setup` when
  the session is already saved; failed requests write nothing.
- A session stores its messages, read paths, "always" tools, start time,
  permissions, fitted `AGENTS.md`, session id, provider, model and folder. Its
  title is the first line of the first user message, shortened, or
  `New session`.
- `/resume` lists the last 10 sessions, newest first, with the current one
  marked and bold, message count, relative time and model, then asks for an
  id; `/resume <id>` loads a session directly.
  Resuming restores the conversation, read paths and "always" tools, keeps the
  original system prompt and start time, and switches to the provider and model
  the session was saved on without rewriting `nido.conf`. It makes one quick
  model-list check: a missing key, unreachable provider or gone model prints the
  error, keeps the conversation loaded, and sends nothing until `/model`,
  `/provider` or `/setup` connects. Current `nido.conf` permissions win: if they
  changed, the system prompt is rebuilt and "always" cleared.
- Save and read failures never break a chat: they print a dim warning, and an
  unusable `sessions.db` leaves nido running with sessions off. Ctrl+C during a
  database call is acknowledged and the in-memory conversation is kept.

### Tools

Every tool result is bounded and says what was cut and how to get the rest.

| Tool          | Default | What it does                                                                                                                                                                                                                                                                                                 |
| ------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `read_file`   | `allow` | Reads exact unnumbered text with optional 1-based `start_line`/`end_line`; pages of up to 300 lines, 2,000 characters per line and 32,000 characters total, stopping at a line boundary. Long lines get a truncation marker; cut pages say how to continue with `start_line`.                                |
| `list_dir`    | `allow` | Lists a folder sorted folders first, then files, alphabetically; 200 entries per page with `offset` paging.                                                                                                                                                                                                  |
| `grep`        | `allow` | Finds a literal case-sensitive `pattern` in UTF-8 text files, with optional `path`, `include` glob and `offset`; one `path:line: text` result per matching line, up to 50 per page. Skips `.git/`, binary or unreadable files and symlinks resolving outside the project.                                    |
| `find_path`   | `allow` | Finds sorted file paths by a project-relative glob (`**`, `*`, `?`), up to 50 per page with `offset`.                                                                                                                                                                                                        |
| `write_file`  | `ask`   | Creates or overwrites a file, creating missing folders, preserving line endings and previewing the first 10 lines numbered.                                                                                                                                                                                  |
| `edit_file`   | `ask`   | Replaces exact `old_text` with `new_text` (optional `replace_all`), matching `\r\n` as `\n`; `old_text` must occur once unless `replace_all` is set. Previews old lines in red and new lines in green.                                                                                                       |
| `delete_path` | `ask`   | Deletes a file, or a folder and everything under it, after checking and counting what is there.                                                                                                                                                                                                              |
| `move_path`   | `ask`   | Moves or renames a file or folder, creating missing destination folders; refuses to overwrite, move outside the project, or move a folder inside itself.                                                                                                                                                     |
| `run_command` | `ask`   | Runs a command in the shell detected at start (`Git Bash` or `cmd /c` on Windows, `bash` or `sh` elsewhere), merges stdout and stderr, keeps the first 64 KiB and last 256 KiB while counting dropped bytes, returns the exit code and output, kills the process tree on Ctrl+C, and stops after 10 minutes. |

- Paths stay inside the project and use `/`: no `..`, absolute paths, `~` or
  drive letters. Symlinks or junctions resolving outside the project are
  refused. `.git/`, `nido.conf`, `sessions.db` files and the root `.env` are
  protected from changes, and the root `.env` from reads; `grep` and
  `find_path` skip any `.env`. The project root cannot be deleted or moved.
  `run_command` can still read `.env` if the user approves a command.
- `read_file` stays exact unnumbered text so `edit_file` can ask for `old_text`
  copied from it; line numbers appear in search results, previews and notes.
- The user sees a status line and short note per call (`12 lines`,
  `9 entries`, `12 matches`, `3 files`, `deleted`, `moved`, exit code and the
  last 5 command lines), while the model gets the bounded result.
- Write and edit calls preview their changes before asking for approval.

### Approval and safety

- `write_file`, `edit_file`, `delete_path`, `move_path` and `run_command` ask
  `◌ allow? [y] yes · [n] no · [a] always (this session)` after their preview.
  `a` allows that tool until `/new`. After `n`, an optional reason line is sent
  to the model; the remaining calls in that reply are skipped. Ctrl+C or
  Ctrl+D at either question stops the turn.
- Each tool has a permission in `nido.conf`: `allow`, `ask` or `deny`.
  Read-only tools default to `allow`; changing tools and `run_command` default
  to `ask`.
- A denied tool is left out of the tool definitions; for `run_command`, the
  shell line leaves the system prompt too. Calling a denied tool anyway
  returns `This tool is turned off.`
- Read before change: an existing file can be changed by `write_file` or
  `edit_file` only after the model has read it with `read_file` in this
  conversation (any range counts). New files need no read. An unread change is
  refused with `Read <path> before changing it.`
- `/new` clears the read paths and "always" allowances; `/tools` keeps the read
  paths and rebuilds the prompt with the original start time and instructions.
- Edits are validated before approval: exact `old_text`, the one-match rule,
  optional `replace_all`, and CRLF-matched-as-LF handling. One that cannot work
  goes back to the model instead of asking the user.
- Delete and move default to `ask` and show previews with file/folder counts.

### Interrupting

- Ctrl+C during an answer stops the stream; the history keeps the partial
  assistant message with `[Interrupted by the user]`.
- Ctrl+C while a command runs kills the process tree and ends the turn.
- Ctrl+C at the prompt exits quietly, like `/exit` and Ctrl+D.

### Configuration

- `nido.conf` is gitignored and uses `key = value` lines, blank lines and `#`
  comments. Values are raw and trimmed. Parsing is strict: bad lines, unknown
  or repeated keys are errors with the line number; an empty `url` and
  disallowed words are errors; missing keys get their defaults except `url`.
  Nested settings use dotted keys.
`provider = llama.cpp|opencode-zen|opencode-go` (default `llama.cpp`), `url` (e.g. `http://127.0.0.1:9931/v1`; asked during setup for llama.cpp, edited in `nido.conf` for a custom OpenCode proxy), `model` (preferred model id), `api_key_env` (optional override of the provider's default key variable), `display.statistics = yes|no`, `display.thinking = full|collapsed`, and `tools.<tool> = allow|ask|deny` for all nine tools. `/model` writes `model`; `/provider` writes `provider`, `url` and `model`; `/setup` writes `provider`, `url`, `display.*` and the active `model`. Each clears `api_key_env` when the provider changes. Setup asks for a URL only for llama.cpp; `/provider` asks no URL and keeps the configured provider's URL. OpenCode presets use their built-in URL.
- `.env` in the project root is read into the same name/value map, with the process environment taking precedence; keys never live in `nido.conf` or transcripts. `/setup` and `/provider` save a newly entered key to `.env` (preserving comments, order and line endings) only after the whole flow succeeds; the key is visible while typing and its line is erased after Enter. Changing provider clears `api_key_env`; saved `.env` keys remain. The root `.env` is protected from `read_file`, `write_file`, edits, moves and deletes, and `grep`/`find_path` skip any `.env`.

### Terminal interface

- An append-only CLI styled with ANSI codes, with no TUI redrawing: status
  lines replace themselves; the only cursor moves clear a status or prompt.
- The top line and terminal title name the active provider and model
  (`nido · <provider> · <model>` and `nido · <provider> · <model> — <folder>`).
- Glyph and color roles: `› ` prompt, `▸` accent tool activity and current
  picker row, `│` dim output rail, `◌` busy status and questions, `◇` finished
  thought, `└─` usage footer; previews show removed lines red and added lines
  green. Reasoning streams dimmed.
- Blocks follow one spacing rule: each printed block starts with a blank line,
  and lines that belong together stay together.

## Missing or planned

These are mentioned in the docs but not implemented yet.

### Context management

- Warn near the model's context size, then shorten old tool results in the
  history, later summarize older turns.
- Extend `/context` with raw tool definitions, token usage and free context.
- Account for the system prompt and `AGENTS.md` size in context management and
  allow tuning the instruction cap to the model's context size.
- Tune `read_file` limits after trying them with a small model.

### Sessions

- Search saved sessions, and delete or rename them.
- Warn or shorten a resumed session's history when it is near the model's
  context size.

### Safety for edits

- Warn when the folder is not a git repository.
- Maybe show `git diff` after a turn that changed files.

### Multiline input (postponed)

`Stdin.line!` sends every line as its own message and Shift+Enter looks like
Enter. Options, simplest first: a trailing `\` continues the line; a `"""` line
starts and ends a block; bracketed paste (`ESC[?2004h`, untested on Windows);
raw mode with a custom line editor (`Tty.enable_raw_mode!` + `Stdin.bytes!`;
[roc-ansi](https://github.com/lukewilliamboswell/roc-ansi) is written for Roc
0.1.0).

### Model loading status

Loads nido starts or waits for (start-up, `/model`) check `/models` every
second and show a live counter. The autoload a chat request triggers is still
open: nothing arrives before a slot starts, an idle timeout fails before the
headers, and checking `/models` before every turn was dropped as too noisy.

### Instruction files

- Configurable instruction files or a size limit in `nido.conf`.
- Parent-folder lookup, nested `AGENTS.md` per folder, and `CLAUDE.md`
  compatibility.
- A dim start-up line saying `AGENTS.md` was loaded.
- Re-read `AGENTS.md` on `/tools` if edits mid-session turn out to matter.

### Tool follow-ups

- `copy_path` and `create_directory` (`write_file` already creates parents).
- Symbol outline for large files (ranges and search first).
- Regex search or `rg` when installed, and context lines for `grep`.
- `run_command`: a timeout setting, per-command approval rules (such as always
  allowing `roc test`), and optional `head_lines`/`tail_lines`.
- `edit_file`: more than one edit per call if real use shows it is needed.

### Other engines and platform

- `llama.cpp` remains the default; OpenCode Zen and OpenCode Go provider
  profiles exist with their URLs, auth and model-list layout. A custom platform
  only if basic-cli lacks something concrete, such as sandboxing.

### Not planned

- MCP, subagents and skills.
- `diagnostics` (needs a language server; `run_command` runs the compiler),
  images and web tools are not part of the current tool plan.
