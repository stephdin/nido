# Behavior

What nido does, string by string. Read before changing user-facing behavior.

## Start-up

nido reads `nido.conf`. The screen shows `nido · connecting to <host>…` (dim) until `/models` answers. If no server answers, it says so and waits (`◌ waiting for the server… 14s`, a check after each 1 s pause; Ctrl+C quits), then clears the screen. It uses the preferred model (`model` in `nido.conf`) if the server lists it: right away if loaded, else after loading it or waiting for it (`◌ loading <name>… 12s`, a check every second). Without one, or if it's gone, the picker asks. Then it shows `nido · <model>`, the folder (dim) and a hint to `/help`. The terminal window is titled `nido · <model> — <folder>`. If `sessions.db` cannot be used, a dim block `Sessions are off: <reason>` follows the title (after any `AGENTS.md` warning).

## Setup

Without `nido.conf`, a setup asks first, at a `setup › ` prompt: the server URL (gaps filled: `127.0.0.1:9931` → `http://127.0.0.1:9931/v1`, a trailing slash dropped; checked right away, waiting while no server answers, Ctrl+C there asks again), then statistics and thinking as numbered lists (`▸` and bold on the current choice). It writes `nido.conf` from `Config.template`, with the answers and the default permissions. Ctrl+C or Ctrl+D quits and writes nothing.

## Picker

A numbered list at a `model › ` prompt: server order, dim `loaded`, `▸` before the current model with its number and name bold; models are shown by their first alias, else their id. Picking loads the model, saves it as preferred and updates the terminal window title; a failed load prints the error and shows the picker again.

## A turn

The `› ` loop runs the agent loop for each line: streamed, full history, at most `Agent.max_steps` (128) steps. The system prompt (`Prompt.system`) has the fixed rules in `Prompt`, the OS (`The operating system is Windows.`), the shell (`Commands run in bash on Windows.`), the project folder (`The project folder is <folder>.`), the UTC time the conversation started (`The conversation started at 2026-12-15T09:30:00Z (UTC).`) and the project instructions when present (see Project instructions); without `run_command` the shell line is left out. The tools are `read_file`, `list_dir`, `grep`, `find_path`, `write_file`, `edit_file`, `delete_path`, `move_path` and `run_command`.

## Sessions

Each conversation is saved to `sessions.db` (SQLite) in the project root. A row is created lazily with the first user message; `/new` and just opening nido write nothing until a message. The conversation is saved after every turn (including interrupted turns) and after `/tools` when the session is already saved. A failed request changes nothing and writes nothing. The title is the first line of the first user message, trimmed and shortened around 60 bytes with `…`, or `New session` when there is no user text. The stored state is the messages, `allowed`, `read`, `started`, `permissions`, fitted `instructions`, model and folder.

`/resume` prints the last 10 sessions, newest first, under a `sessions` heading: `▸ 12  Fix the parser bug · 14 messages · 2m ago · lfm3-1.7b`. The current session has `▸`, its id and title bold, and the rest is dim; other rows start with spaces. Times are `just now`, `<n>m ago`, `<n>h ago` or `<n>d ago`; counts are `1 message` or `<n> messages`. With none, it prints dim `No saved sessions yet.` and changes nothing. Otherwise it adds a dim hint `Pick a session by id, or press Enter to keep the current session.` and a `sessions › ` prompt. A listed id resumes that session; anything else prints dim `Type one of the numbers above.` Enter, Ctrl+C or Ctrl+D leave the session as it was with dim `Session unchanged.` (Ctrl+C and Ctrl+D on a new line). `/resume <id>` loads that session directly; a missing one prints dim `No saved session #<id>.` and a failed read prints dim `Sessions could not be read: <reason>`.

Resuming clears the screen, shows the title, then `Resumed #12 · <title> · <n> messages.` It restores the messages, read paths, `allowed` tools, start time, instructions and permissions. Current `nido.conf` permissions win: if the stored permissions differ, `Session.with_permissions` rebuilds the system prompt and clears `allowed`; if they match, the conversation stays as saved. The stored system prompt and start time are kept (so `/new` is still how a changed `AGENTS.md` is picked up), and the current active model is used; the stored model id is only shown in the list.

Save failures never break a turn: a dim block `Sessions could not be saved: <reason>` is printed once per run and the chat continues. A Ctrl+C during a database call is acknowledged there; the save is reported as `interrupted` and the conversation in memory is kept. `sessions.db` and its `-wal`/`-shm` files are gitignored and protected from tool writes like `nido.conf`.

## Project instructions

At start-up and on `/new`, a conversation starts by reading `AGENTS.md` from the project root through `Tools.Files.read_file!` (the project path rules and symlink checks apply). A missing, empty, unreadable or non-UTF-8 file is left out silently; the read is not a tool call, adds nothing to the read paths and shows no `▸ reading` line. The trimmed text goes into the system prompt whole up to 32,000 Unicode characters (the same cap as one `read_file` page), after a blank line under `Follow the project instructions in AGENTS.md:`. Placeholders are filled in the template before the file is added, so text in `AGENTS.md` is never interpolated. Over the cap, the text is cut at the last line boundary before 32,000 characters (or at 32,000 characters when its first line is longer) and ends with `[AGENTS.md is longer; the rest is cut.]` on its own line; after the title at start-up and after `/new`, the user also sees a dim block: `AGENTS.md is 52000 characters; the model got the first 31800. Shorten it to send the rest.` No line is printed when the file fits or is missing. `/tools` rebuilds the prompt with the instructions the conversation already has; `/model` and `/setup` keep them too.

## Reading files

`read_file` takes `path` and optional `start_line` and `end_line` (1-based, inclusive; numbers or numeric strings). `start_line` defaults to 1 and clamps to at least 1; `end_line` defaults to the last line and clamps to at least `start_line` and at most the last line, so an end before the start still returns one line. A start past the last line returns `File <path> has N lines. start_line M is past the end.` (`1 line` for one). Otherwise the file's lines come back unnumbered, keeping its `\n` or `\r\n` endings, and a final newline doesn't add a line. One call sends at most 300 lines, 2000 Unicode characters per line and 32,000 characters in total, stopping at a line boundary; a longer line ends with `... (line truncated to 2000 chars)`. A cut page ends with `[Lines 301–600 of 1240. Read more with start_line: 601.]`; a last page has no note. The user's note says `12 lines` (`1 line` for one), or `lines 301–600 of 1240` when the page was cut, `empty` for an empty file and `past the end` for a start past it. The model is told the truncation marker is not file text and to use `run_command` for the full line.

## Listing folders

`list_dir` lists a directory (`.` when `path` is missing or empty) with an optional 0-based `offset` (a number or numeric string; negative or missing is 0). Entries are sorted before printing: folders first, then files, each alphabetical ignoring ASCII case; the output is one path per line, folders ending in `/`. At most 200 entries are sent per call; a cut page ends with `[Showing entries 1–200 of 850. Use offset: 200.]`, and a later page repeats it with its own numbers. An offset at or past the last entry returns `Directory <path> has 850 entries. offset 900 is past the end.` (`1 entry` for one). The user's note is `9 entries` (`1 entry` for one) or `empty`; `▸ listing <path>` shows no offset.

## Searching files

`grep` takes a literal case-sensitive `pattern` and optional `path` (default `.`), `include` glob and 0-based `offset` (numbers or numeric strings; negative or missing is 0). It searches UTF-8 text files under the path, skipping `.git/`, unreadable or binary files and symlinks resolving outside the project. One result per matching line is `path:line: text` (1-based), with long lines cut like `read_file` (`... (line truncated to 2000 chars)`). At most 50 matches are sent per call; a cut page ends with `[Showing matches 1–50 of 312. Use offset: 50.]`. No matches says `No matches for <pattern>.`; an offset past the last match says `Found 3 matches for <pattern>. offset 50 is past the end.`; a missing path says `Path not found: <path>.` and other failures `Could not search <path>: <message>.` The user sees `▸ searching <pattern>` with a note `12 matches` (`1 match` for one, `no matches` for none, `not found`, or `could not search: <message>`).

`find_path` takes a `pattern` glob and optional 0-based `offset`. Patterns are over project paths relative to the root: `**` matches zero or more folders, `*` does not cross `/`, `?` is one character. It returns sorted file paths only (folders are for `list_dir`), at most 50 per call with the same `[Showing matches ...]` note. No files says `No files match <pattern>.`; an offset past the last file says `Found 3 files matching <pattern>. offset 50 is past the end.` Walk failures say `Could not find files: <message>.` The user sees `▸ finding <pattern>` with a note `3 files` (`1 file` for one, `no files`, or errors).

## While the model answers

Until text shows, a status line says what the server does: `◌ waiting…`, `◌ reading prompt · ██████░░░░ 61%`, `◌ thinking…`; while a tool call streams in, `◌ writing a tool call · write_file · 3.2 kB`. In each, `◌` and the lead are in the accent color, the rest dim, and the prompt bar has 10 cells filled in the accent color. Reasoning streams dimmed (with `thinking = collapsed`, one status line per step counts, `◌ thinking for 2s · 340 tokens`, and becomes `◇ thought for 12s · 340 tokens` when the answer starts or the step ends), then the answer. A call that runs without asking prints one line (`▸ reading <path>`, `▸ listing <path>`, the arrow and verb in the accent color) with a dim note when done (`2 lines`, `lines 301–600 of 1240` when paged, `9 entries`, `12 matches`, `3 files`, `not found`: each tool module's `note`). After the answer (unless `statistics = no`), a dim footer sums up the turn: `└─ 1.7k in · 262 out · 14.7 tok/s · 58s · ctx █░░░░░░░░░ 2% of 32.8k` (prompt tokens read, tokens generated, generation speed, the turn's time, context in use of the model's context size, with a 10-cell bar filled in the accent color).

## Approval

A `write_file` or `edit_file` call is checked first: the path rules (which also block `.git/` and `nido.conf`, and refuse paths that resolve outside the project), then the file is read. A file that already exists can only be changed after the model has read it in this conversation: a successful `read_file` (any range) remembers the path, creating a new file needs no read, and changing an unread path is refused with `Read <path> before changing it.` For an edit, `old_text` must occur once, or any number of times with `replace_all`, matched with `\r\n` read as `\n`. One that can't work goes back to the model and shows as `▸ write <path>` / `▸ edit <path>` with the message dimmed after the rail (`│ `) on the next line. Otherwise nido shows a preview (`▸ write <path>  (new file, 12 lines)` or `(3 lines, replaces 40)`, then the first 10 lines numbered after the rail; `▸ edit <path>:<line>`, `(5 places)` with `replace_all`, then the old lines red with `-` and the new ones green with `+` after the rail) and asks `◌ allow? [y] yes · [n] no · [a] always (this session)` with the keys in brackets and bold accent; after an answer the prompt line is erased, and anything else asks again on that line. `a` allows that tool until `/new`. After `n`, `◌ why deny? (Enter to skip · sent to the model)`: the result is "The user denied this: <reason>", or without one "The user denied this. Don't try it again; ask the user what to do instead."; the reply's remaining calls are skipped (dim `▸ skipped write <path>`, "Not run: the user denied an earlier call."). Ctrl+C or Ctrl+D at either question stops the turn. An approved call gets its note on its own line (`created · 2 lines`, `edited · 5 places`). Writes create missing folders; writes and edits keep a file's line endings.

## Deleting and moving

`delete_path` checks the path (inside the project, not the project root, `.git/` or `nido.conf`), confirms it exists and counts what is there before asking. Its preview is `▸ delete src/old.roc  (40 lines)` for a file (`1 line` for one) or `▸ delete src/old/  (12 files, 3 folders)` for a folder's direct entries (`1 file`, `1 folder` singular), followed by the normal `◌ allow?` question. It deletes a file or a folder and everything under it; the model gets `Deleted src/old.roc.` or `Deleted src/old/ (12 files, 3 folders).` and the user's note is `deleted` (`could not delete: <message>` on failure). A missing target says `Path not found: <path>.` and a failed check says `Could not delete <path>: <message>.`

`move_path` checks both paths the same way, requires `from` to exist and `to` not to exist, refuses moving a path inside itself and creates missing destination folders. Its preview is `▸ move src/a.roc → src/b.roc`, followed by the normal `◌ allow?` question. The model gets `Moved src/a.roc to src/b.roc.` and the user's note is `moved`. Missing `from` says `Path not found: <from>.`; an existing destination says `Path already exists: <to>. Choose a new path.`; a self-move says `Cannot move <from> inside itself.`; other failures say `Could not move <from> to <to>: <message>.`

## Commands

`run_command` is asked the same way (`▸ run <command>`) and runs in the shell `Shell.detect!` picked at start: Git for Windows' bash (at its install paths only; `bash` on PATH may be WSL's), else `cmd /c`; bash or sh elsewhere. stdout and stderr come as one stream, stdin is empty. The adapter keeps only the first 64 KiB and last 256 KiB of output and counts the bytes dropped between them. A status line counts while it runs (`◌ running · 47s · <last output line>`), then its last 5 lines show dimmed after the rail, plus `exit code 1` if not 0. Ctrl+C kills it (and the processes it started) and ends the turn; after `RunCommand.timeout_ms` (10 min) it is killed too. The model gets the exit code first, then the kept output; where bytes were dropped, `[… N bytes cut …]` appears on its own line before the existing cut to the first 20 and last 80 lines.

## Ctrl+C

During an answer it stops the answer (dim `Interrupted.`); the history keeps the turn up to there, ending in an assistant message with the answer so far and `[Interrupted by the user]` (`Agent.interrupted`). At the prompt it exits quietly, like `/exit` and Ctrl+D.

## Slash commands

Unknown ones print a note instead of going to the model.

- `/new` resets the history to the system prompt (reading `AGENTS.md` again), forgets "always" and the read paths, starts a new unsaved session, clears the screen and shows the title again, resetting the terminal window title too.
- `/model` shows the picker; Enter, Ctrl+C or Ctrl+D keep the current model (dim `Model unchanged.`). The conversation is kept; Ctrl+C while loading stops waiting and keeps the old model.
- `/setup` asks the setup's questions with the current values and applies them at once; a new URL keeps the current model if that server lists it, else the picker shows, and the terminal window title follows the active model. Ctrl+C cancels without saving.
- `/tools` asks for each tool in turn at a `tools › ` prompt (`allow`, `ask` or `deny`; Enter keeps, Ctrl+C cancels), saves to `nido.conf` and applies from the next message, keeping the conversation: `Session.with_permissions` rebuilds the system prompt with the original start time and instructions, forgets "always" and keeps the read paths. A denied tool is left out of the tool list (for `run_command`, the shell line leaves the prompt too); a call to it anyway gets "This tool is turned off."
- `/context` prints what the model is given, in one block, and changes nothing and sends no request: the current system prompt exactly as the model gets it (rules, OS, shell, project folder, start time and the fitted `AGENTS.md`, with its cut note when cut), the tools offered to the model by name in `Tools.all` order (denied tools are left out) and the message counts by role (`0` counts still shown; a section with no entries, like `tools (0)`, has no list line):

  ```
  context

  system prompt
  <text>

  tools (9)
  read_file, list_dir, grep, find_path, write_file, edit_file, delete_path, move_path, run_command

  messages (12)
  1 system · 4 user · 5 assistant · 2 tool
  ```

- `/resume` opens the sessions picker; `/resume <id>` loads that session directly (see Sessions).
- `/help` lists commands and keys.
- `/exit` quits.

## Configuration

`nido.conf` is gitignored, written by the setup on first start and changed by `/setup`: blank lines, `#` comments, `key = value` (values raw, trimmed). Strict: bad lines, unknown or repeated keys are errors with the line number. Nested settings use dotted keys.

Keys: `provider = llama.cpp|opencode-zen|opencode-go` (default `llama.cpp`; the other two are presets for OpenCode Zen and Go), `url = http://.../v1`, `model = <id>` (the preferred model; nido rewrites only that line with `KeyValue.set`, and only when it changes), `api_key_env = <variable>` (optional; overrides the provider's default key variable), `display.statistics = yes|no`, `display.thinking = full|collapsed` and `tools.<tool> = allow|ask|deny` for `read_file`, `list_dir`, `grep`, `find_path` (default `allow`), `write_file`, `edit_file`, `delete_path`, `move_path`, `run_command` (default `ask`). A missing key gets its default (except `url`), an empty `url` is an error (`EmptyValue`), and a word not allowed is an error (`BadValue`). nido never unloads models; the router evicts when full.

`.env` in the project root is read at start: blank lines and `#` comments are skipped, `export ` is optional, `KEY=VALUE` is split at the first `=` with trimmed key and value, matching surrounding single or double quotes are stripped, and duplicate names take the last value. A malformed line is an error with its line number. The process environment overrides `.env`. A missing required key is `OPENCODE_API_KEY is not set. Add it to .env or the environment.` Keys are never stored in `nido.conf` or printed.
