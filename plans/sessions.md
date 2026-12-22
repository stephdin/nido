# Session management with SQLite

## Goal

- Save each conversation to `sessions.db` as it goes.
- List recent sessions and resume them with a small numbered picker.
- Keep the core pure; SQLite stays in an adapter.

## Names

`agent/Session.roc` already exists and is the API for user interfaces. To avoid
three `Sessions.roc` files, the saved form of a conversation gets its own word:
a **transcript**. User-facing language stays "session" (`/resume`, printed
strings); `transcript` is the internal name for the stored data.

| Concern                                                | Module                         | Notes         |
| ------------------------------------------------------ | ------------------------------ | ------------- |
| Pure saved shape, port, encoding, title, relative time | `agent/Transcript.roc`         | new           |
| SQLite implementation of `Transcript.Store`            | `adapters/TranscriptStore.roc` | new           |
| `/resume` picker                                       | `cli/Resume.roc`               | new           |
| Conversation API                                       | `agent/Session.roc`            | unchanged     |
| Text for the human                                     | `cli/View.roc`                 | new functions |

Rejected alternatives: `History` (already means the message list in `Turn` and
`Conversation`), `Journal` and `Archive` (wrong connotation for live,
resumable conversations), `SessionsDb` / `SessionStore` (still "session" in
the filename).

The port lives in `agent/Transcript.roc`, not `Session.roc`: `Transcript`
imports `Session` for `Session.Conversation`, and `Session` never imports
`Transcript`, so there is no cycle.

## Architecture

```
Repl ──▶ Transcript.Store (port, declared in agent/Transcript.roc)
             ▲
             │ implemented by
      adapters/TranscriptStore.roc ──▶ pf.Sqlite ──▶ sessions.db
```

- `Transcript.Store` is passed beside `Session.Ports` and `Config.Save`, like
  `Config.Save` already is.
- `Transcript` is pure: types, row encoding and decoding, title from the first
  user message, relative time.
- `TranscriptStore` owns the schema, SQL and the `Sqlite.Db` connection. It
  captures the connection in the closures it returns.
- `cli/Resume.roc` follows `cli/Picker.roc`: numbered list, one prompt, no
  redrawing.
- `main.roc` opens the store and passes it to `Repl.run!`.

### Port and types

```roc
Transcript.Store : {
	save! : Saved => Try(U64, [StoreErr(Str)]),
	load! : U64 => Try(Stored, [StoreErr(Str), Missing]),
	recent! : U64 => Try(List(Summary), [StoreErr(Str)]),
}

Summary : {
	id : U64,
	title : Str,
	updated_ms : U64,
	messages : U64,
	model : Str,
}

Saved : {
	id : Try(U64, [Unsaved]),
	conversation : Session.Conversation,
	model : Str,
	folder : Str,
	now_ms : U64,
}

Stored : {
	id : U64,
	conversation : Session.Conversation,
	model : Str,
	folder : Str,
	created_ms : U64,
	updated_ms : U64,
}
```

- `save!` inserts when `id` is `Err(Unsaved)` and updates otherwise; it
  returns the session id.
- `recent!` returns the newest `limit` sessions by `updated_ms` descending.
- `StoreErr(Str)` carries a message already suitable for the dim warning.
- `TranscriptStore.open!` returns the store. If the database cannot be opened or
  the schema is newer than this nido, it returns a store whose calls fail with
  the same `StoreErr`, plus the reason so `main.roc` can warn once at start.

## Storage

Default location: `sessions.db` in the project root. It is gitignored and
write-protected from tools like `nido.conf`. Add `sessions.db`,
`sessions.db-wal` and `sessions.db-shm` to `.gitignore` and to
`Tool.check_writable`.

Connection settings: `journal_mode = WAL`, `foreign_keys = ON`, the default
5-second `busy_timeout`. Track schema changes with `PRAGMA user_version`
(start at 1); refuse a version newer than this nido knows.

```sql
CREATE TABLE IF NOT EXISTS sessions (
	id INTEGER PRIMARY KEY,
	title TEXT NOT NULL,
	created_ms INTEGER NOT NULL,
	updated_ms INTEGER NOT NULL,
	started TEXT NOT NULL,       -- conversation start, for the system prompt
	model TEXT NOT NULL,
	folder TEXT NOT NULL,
	permissions TEXT NOT NULL,   -- JSON: [{ tool, permission }]
	allowed TEXT NOT NULL,       -- JSON: [tool]
	read TEXT NOT NULL,          -- JSON: [path]
	instructions TEXT NOT NULL   -- JSON, empty when there is none
);

CREATE TABLE IF NOT EXISTS messages (
	session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
	seq INTEGER NOT NULL,
	message TEXT NOT NULL,       -- JSON, the same shape as Chat.message_json
	PRIMARY KEY (session_id, seq)
);
```

- A message row stores the OpenAI JSON shape `Chat.message_json` already
  produces. Add `Chat.parse_message : Str -> Try(Chat.Message, [BadMessage])`
  so encoding and decoding are symmetric and tested in `llm/Chat.roc`.
  Search can later use `json_extract(message, '$.content')` or a dedicated
  column in a migration.
- `allowed` and `read` are JSON string arrays; `permissions` is JSON with the
  words `allow`, `ask`, `deny`; `instructions` is JSON of
  `Prompt.Instructions` or `NULL`.
- One save is one transaction: insert or update the `sessions` row, then
  replace that session's messages (`DELETE` then insert all current messages).
  Replacing handles `/tools` changing message 0 and interrupted turns without
  tracking message counts; it is cheap at normal history sizes. If histories
  grow large, append only the new tail later.
- Getting a new id: `SELECT last_insert_rowid()` after the insert, or
  `query_one!("INSERT … RETURNING id", …)`. `execute!` rejects statements with
  result columns, so `INSERT … RETURNING` must go through `query_one!`; verify
  which works in a throwaway app before relying on it.
- Timestamps use the existing `Clock.ms!` epoch milliseconds; `2m ago` is pure
  arithmetic. `started` stays the ISO string used by the system prompt.
- Title: first line of the first user message, trimmed, cut around 60
  characters with `…`, fallback `New session`.

## Lifecycle

- **Lazy creation**: no row until the first user message, so opening nido and
  quitting leaves no empty sessions. `/new` writes nothing until a message.
- **Save after every turn**, including interrupted turns (the partial
  assistant message is already in history), and after `/tools` (system prompt
  and "always" changed). A failed request changes nothing, so nothing is
  written. Save on quit is unnecessary once these points are covered.
- **Save failures never break a turn**: print a dim warning once per run and
  keep going. An unreadable, corrupt, read-only or locked database warns once
  at start and runs without persistence.
- **Ctrl+C during SQLite**: `pf.Sqlite` returns `Interrupted`. The adapter
  acknowledges it with `Signal.poll!()` right where it notices it, per the
  house rule, and returns `StoreErr("interrupted")`; the in-memory
  conversation is untouched.
- Two nido instances in one project rely on WAL and the busy timeout; a
  `Busy` failure becomes a dim save warning.

## Resume semantics

- Restore `messages`, `started`, `instructions`, `allowed`, `read` and
  `permissions`.
- Current `nido.conf` permissions win. If the stored permissions differ from
  the config, run `Session.with_permissions` (rebuilds the prompt, clears
  "always"); if equal, keep the conversation as saved.
- Keep the stored system prompt and original start time so the server cache
  stays warm and `/context` shows what the model actually has. `/new` remains
  the way to pick up a changed `AGENTS.md`.
- Resume uses the current active model. The stored model id is for display
  only; do not auto-switch models.
- Restored history may be large. Show the message count and leave trimming and
  summarization to the context management work; optionally add a dim warning
  when the history is big.

## Commands and UI

- `/resume` prints the last 10 sessions, newest first, current marked, at a
  `sessions › ` prompt, like the model picker:

  ```
  sessions
  ▸ 12  Fix the parser bug · 14 messages · 2m ago · lfm3-1.7b
    11  ...
  ```

  A listed session id resumes, Enter / Ctrl+C / Ctrl+D cancels, and an empty
  list just prints `No saved sessions yet.` `/resume <id>` resumes directly;
  `Input` treats any slash command with a space as a message except
  `/resume <id>`.

- On resume: clear the screen, show the title, then a block like
  `Resumed #12 · Fix the parser bug · 14 messages.` A short recap (last user
  line plus a truncated last answer) is optional.
- `/new` resets the session id to `Err(Unsaved)`.
- Start-up still opens a fresh conversation. A dim `Last session #12 · /resume`
  hint is optional.
- Proposed strings (to be made exact in `docs/behavior.md`):

  | Where                      | Text                                                                |
  | -------------------------- | ------------------------------------------------------------------- |
  | Prompt                     | `sessions › `                                                       |
  | Empty list                 | `No saved sessions yet.`                                            |
  | Picker hint                | `Pick a session by id, or press Enter to keep the current session.` |
  | Invalid number             | `Type one of the numbers above.`                                    |
  | Resumed                    | `Resumed #12 · Fix the parser bug · 14 messages.`                   |
  | Store unavailable at start | `Sessions are off: <reason>` (dim)                                  |
  | Save failed                | `Sessions could not be saved: <reason>` (dim, once)                 |
  | Help                       | `/resume` entry                                                     |

## Files to change

- New: `src/agent/Transcript.roc`, `src/adapters/TranscriptStore.roc`,
  `src/cli/Resume.roc`.
- `src/main.roc`: open `TranscriptStore` and pass the store to `Repl.run!`.
- `src/cli/Repl.roc`: current session id, save after turns and `/tools`,
  `/resume`, reset on `/new`.
- `src/cli/Input.roc`: `Sessions`, `Resume(Try(U64, [Unnumbered]))`, parser and
  tests.
- `src/cli/View.roc`: sessions list, prompt, resumed block, warnings, help.
- `src/llm/Chat.roc`: `parse_message` and round-trip tests.
- `src/agent/Tool.roc`: protect `sessions.db` and its WAL sidecars from writes.
- `.gitignore`: add the database and sidecar files.
- `docs/architecture.md`: new modules, the `Transcript` word, the port.
- `docs/behavior.md`: exact session strings and behavior.
- `docs/features.md`: move Sessions from Missing to Available; replace the old
  "one JSON line per message" plan.
- `docs/roc-0.1.md`: verified `pf.Sqlite` facts (queries, decoders,
  `Interrupted`, pragmas, `last_insert_rowid` / `RETURNING`).

## Tests

- `Chat`: `parse_message(message_json(m)) == Ok(m)` for system, user,
  assistant with and without tool calls, tool, and malformed JSON.
- `Transcript`: title (first line, trim, cut, fallback, no user message),
  permissions and instructions JSON round-trip, relative time boundaries,
  message row mapping.
- `Input` and `View`: `/resume`, `/resume <id>`, invalid numbers, empty list,
  list formatting.
- `TranscriptStore` is effectful and cannot be tested with `expect`: verify with
  a throwaway app in `src/` (save, load, recent, re-save, corrupt file, busy
  lock, read-only file, Ctrl+C) and delete it afterwards.
- Finish with `task fmt`, `task check`, `task test`.

## Implementation order

1. `Chat.parse_message` plus tests.
2. `agent/Transcript.roc` pure types, encoding, title, relative time, tests.
3. `adapters/TranscriptStore.roc`, verified with a throwaway app.
4. `Input`, `View`, `cli/Resume.roc`, `Repl`, `main.roc`.
5. `Tool.check_writable` and `.gitignore`.
6. Docs, then `task fmt`, `task check`, `task test`.

## Defaults unless changed

- Location: project-root `sessions.db` (not `.nido/` and not per-user).
- `/resume <id>` supported; `/resume` alone opens the picker.
- No delete or rename in this pass; easy to add at the picker later.
- Model writes to `sessions.db` are blocked; reads are not special-cased.
