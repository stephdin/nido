# Plan: tool improvements

The first tool plan is done: `write_file`, `edit_file`, `run_command` and approval
work. This plan improves the existing five tools (`read_file`, `list_dir`,
`write_file`, `edit_file`, `run_command`) and adds the few more a coding agent
needs (`grep`, `find_path`, `delete_path`, `move_path`).

The shapes follow the agent tools running in Zed (the ones this session uses),
simplified where nido's pure Roc core, approval flow or small local models make
it better. Read `docs/architecture.md` and `docs/behavior.md` before changing what
the model or user sees; each step updates their strings.

## Principles

- **Keep the house shape.** One module per tool in `agent/tools/` (`tool`,
  `parse`, `result`, `note`), `Tools.Action`, `prepare!`/`perform!`, permissions,
  preview/approval, path checks. `Tools.all` and `/tools` pick up new tools; a
  denied tool stays out of the definitions.
- **A tool, one job.** Small flat schemas with optional fields; read-only tools
  default to `allow`, changing tools to `ask`. Prefer a new tool to a
  multi-purpose flag.
- **Every result is bounded.** A read, listing, search or command result has a
  hard cap and says exactly what was cut and how to get the rest. No tool may
  grow with file or command size.
- **Tolerant parsing.** Clamp bad ranges and accept numbers as strings where a
  small model may quote them; never fail a call over a recoverable off-by-one.
- **Exact text for edits.** `read_file` stays unnumbered text (unlike Zed's
  `cat -n` line numbering): `edit_file` asks for `old_text` copied from it, and
  small models copy line numbers into `old_text`. Line numbers appear in search
  results, previews and notes instead.
- **Paths stay inside the project.** New tools use `Tool.check_path` /
  `Tool.check_writable`; `.git/` and `nido.conf` stay protected for changes;
  never allow deleting or moving the project root.
- **Small is fine.** Skip `diagnostics`, `fetch`, web search, skills and
  subagents; skip `create_directory` (`write_file` creates folders), `copy_path`
  and renaming `list_dir`/`run_command` for now. Open items are below.

## Existing tools

### `read_file`

- Arguments become `{ path, start_line?, end_line? }`, 1-based and inclusive,
  like Zed's tool. Both bounds accept a JSON number or numeric string.
- Defaults and clamping: `start_line` defaults to 1 and is clamped to `>= 1` (a
  `0` becomes 1); `end_line` defaults to the end of the file and is clamped to
  `>= start_line` and to the last line, so `end < start` still returns one line.
  `start_line` past EOF returns a sentence: `File X has N lines. start_line M is
past the end.`
- One call returns at most `max_lines` (300) lines, `max_line_chars` (2000)
  characters per line, and `max_chars` (~32,000) characters in total, whichever
  comes first, stopping at a line boundary. Longer files are read in pages with
  `start_line`; no symbol outline in v1 (Roc has no parser here; ranges and
  search cover it).
- Page cut: the result ends with a bracketed note:

  ```
  [Lines 301–600 of 1240. Read more with start_line: 601.]
  ```

  Raw content stays exact above the note. A requested range larger than the page
  is clamped the same way. A last page shows no note.

- Long lines: a line over `max_line_chars` is cut at that many Unicode
  characters and ends with `... (line truncated to 2000 chars)`, like Zed. The
  description tells the model the marker is not file text, and to use
  `run_command` or `grep` (once it exists) for the full line. Count characters,
  not bytes.
- Line endings stay the file's: CRLF counts as one line break and is returned as
  it is, so copying `old_text` still works. A final newline doesn't add a line.
- Note for the user: `12 lines`, or `lines 301–600 of 1240` when paged (`note`
  stays the few-words status after `▸ reading`).
- The port stays `read_file! : Str => ...` returning the whole file; slicing and
  counting are pure in `ReadFile` and tested with `expect`s.

### `list_dir`

- Sort entries before printing: folders first, then files, each alphabetically
  (case-insensitive), so repeated calls and tests are stable.
- Add optional `offset` (0-based, default 0) to page listings of more than
  `max_entries` (200): `[Showing entries 1–200 of 850. Use offset: 200.]`.
  Out-of-range offsets get a sentence with the total. Empty, not-a-directory and
  not-found results stay as they are.
- Same tool name and config key (`tools.list_dir`).

### `write_file`

- No schema change. It already creates folders, protects `.git/` and
  `nido.conf`, keeps line endings and previews the first 10 lines.

### `edit_file`

- No schema change in this plan: exact `old_text`/`new_text`, `replace_all`, CRLF
  matching, the one-match rule and the line-numbered preview. One edit per call
  stays easier for small models than Zed's edit lists; add multiple edits only
  if real use asks for it.

### `run_command`

- Bound memory in `adapters/Shell.roc`: keep a head (`head_bytes`, ~64 KiB) and a
  tail (`tail_bytes`, ~256 KiB) and count what is dropped between them, instead
  of `$bytes.concat` on every piece forever. Progress and the final result carry
  only that window; this also stops the per-second `Str.from_utf8_lossy` of an
  ever-growing buffer.
- `Tools.Shell.run!` / `RunCommand.Outcome` carry the kept head, kept tail and
  dropped byte count; `RunCommand` stays pure and renders `[… N bytes cut …]`
  before its existing line cut (first 20, last 80 lines for the model). The user
  still sees the last 5 lines and the exit code.
- Keep shell detection, empty stdin, one tick per second, Ctrl+C killing the
  process tree, and the 10-minute safety timeout. The timeout stays a constant
  for now (a setting and per-command rules are later, below).

## New tools

### `grep` (read-only, default `allow`)

- Arguments: `{ pattern, path?, include?, offset? }`.
  - `pattern`: literal text to find, case-sensitive. No regex in v1 (Roc has no
    regex builtin; an `rg`-backed fast path can come later without changing the
    schema).
  - `path`: folder or file to search, inside the project; default `.`.
  - `include`: optional glob over project paths, like `*.roc` or
    `src/**/*.roc`.
  - `offset`: 0-based match to start at, default 0.
- Search every UTF-8 text file under `path`, skipping `.git/`, unreadable/binary
  files and symlinks that resolve outside the project. Match line by line; one
  result per matching line: `path:line: text` with 1-based line numbers, like
  the roadmap asked. Long matching lines are cut like `read_file`.
- Return at most 50 matches per call. If there are more: `[Showing matches 1–50
of 312. Use offset: 50.]`; a narrower `path`/`include` gets the rest. No
  context lines or syntax-aware ancestors in v1.
- Pure matching in `Grep`; it gets a list of file paths from `Tools.Files` (new
  recursive `walk!` port) and reads them through `read_file!`. Tests build small
  fake trees of paths and contents, with no filesystem.

### `find_path` (read-only, default `allow`)

- Arguments: `{ pattern, offset? }`. `pattern` is a glob over project paths
  relative to the root, matching what Zed's `find_path` takes: `**/*.roc`,
  `src/**/*.roc`, `*`, `?`. Returns file paths only (use `list_dir` for
  folders), sorted alphabetically.
- At most 50 paths per call, with `offset` and the same more-note as `grep`.
- Reuses the `walk!` port and a small pure `Glob` module shared with `grep`;
  glob edge cases (`**` matches zero or more folders, `*` does not cross `/`,
  `?` is one character) have `expect`s.

### `delete_path` (default `ask`)

- Arguments: `{ path }`. Deletes a file, or a folder and everything under it.
  `prepare!` checks the path (not the project root, not `.git/`/`nido.conf`),
  confirms it exists and counts what is there; the preview shows:

  ```
  ▸ delete src/old.roc  (40 lines)
  ▸ delete src/old/  (12 files, 3 folders)
  ```

  The normal approval question follows; the model result says what was deleted
  (`Deleted src/old.roc.` or counts).

- Files port gains `delete!`; the adapter refuses anything resolving outside the
  project.

### `move_path` (default `ask`)

- Arguments: `{ from, to }`. Moves or renames a file or folder; both paths checked
  writable, `from` must exist, `to` must not exist (no silent overwrite), the
  project root is refused, a folder can't move inside itself, and missing
  destination folders are created. Preview: `▸ move src/a.roc → src/b.roc`.
  Result: `Moved src/a.roc to src/b.roc.`.
- Files port gains `move!` (the adapter checks both sides inside the project).

## Safety later

- **Read before change** (old open item; do after the tools above).
  `Conversation` remembers paths read with `read_file`, threaded like `allowed`
  through `Agent.Turn`/`Session`. `edit_file` and `write_file` replacing an
  existing file require the path to have been read in this conversation; new
  files don't. A range read counts. Missing: `Read X before changing it.` `/new`
  clears the list; `/tools` keeps it. Delete and move already default to `ask`
  and show previews.
- **Output and settings follow-ups:** optional `head_lines`/`tail_lines` on
  `run_command` (Zed's terminal tool has them), a timeout setting, and finer
  rules like "always allow `roc test`". Not in v1.

## Settings

`/tools` iterates `Tools.all`, so new tools appear automatically. Add defaults and
template keys in `config/default.conf`:

```
tools.grep = allow
tools.find_path = allow
tools.delete_path = ask
tools.move_path = ask
```

Existing `nido.conf` files keep working (missing keys get each tool's default);
tests in `Config` cover the new words. Read-only search tools default `allow`
like `read_file`/`list_dir`; change tools default `ask`. A `deny` tool stays out
of the definitions as today.

## Architecture

- New tool modules in `src/agent/tools/`: `Grep.roc`, `FindPath.roc`,
  `DeletePath.roc`, `MovePath.roc`, each exporting `tool`/`parse`/`result`/`note`
  (change tools also `prepare`/state and `ToolView.preview`), with pure tests.
  `Glob.roc` holds the shared glob matcher.
- `Tools.Action` gains `Grep`, `FindPath`, `DeletePath`, `MovePath` cases, each
  handled in `Tools.prepare!`, `perform!` and `spec`; `Tools.summary` handles
  `from`/`to`; `ToolView.doing`/`preview`/`started`/`finished` get their lines.
- `Tools.Files` grows `walk!`, `delete!` and `move!`; `adapters/Files.roc`
  implements them with `Path` and the existing `inside!` checks.
- `Tools.Shell` returns bounded head/tail plus dropped bytes;
  `adapters/Shell.roc` implements the bounded buffer; `RunCommand.Outcome` and
  `ToolView.ended` follow.
- `ReadFile` and `ListDir` stay pure over the current port/text;
  `Tool.check_writable` gains a project-root refusal used by the file tools.
- Each step updates `docs/behavior.md` string by string,
  `config/default.conf`/`Config` tests, and `Tools`/module `expect`s. `task fmt`,
  `task check` and `task test` must pass.

## Order

1. `read_file`: ranges, clamping, pagination, long-line cap, continuation notes,
   tests and behavior docs.
2. `list_dir` sorting + `offset`; `run_command` bounded output buffer (adapter +
   `RunCommand` + `ToolView`). Both close existing unbounded results.
3. Search: `Tools.Files.walk!`, `Glob`, `find_path`, `grep`, default permissions,
   behavior/config docs.
4. `delete_path`, `move_path`: Files port, previews, approval, behavior/config
   docs.
5. Read-before-change guard in `Session`/`Agent`.

## Open / later

- `copy_path` (text copies are `write_file`; binary/folder copies only if needed)
  and `create_directory` (`write_file` already creates parents).
- Symbol outline for large files (needs language parsing; ranges and search
  first).
- Regex search or `rg` when installed, `grep` context lines; tuning `read_file`
  limits after trying with a 1.7B model.
- `run_command` timeout setting, per-command approval rules, optional
  `head_lines`/`tail_lines`.
- `edit_file` multiple edits per call if real use shows one is too slow.
- `diagnostics` (needs a language server; `run_command` runs the compiler),
  images, web tools, skills and subagents are not part of this plan.
