# Roc 0.1.0 notes

Environment, basic-cli 0.29.0 APIs and verified Roc 0.1.0 syntax. When something here turns out wrong, update this file.

## Environment

- Roc **0.1.0** on PATH as `roc`; Windows 11, Git Bash.
- `roc <file>.roc` runs, plus `roc build`, `check`, `test`, `fmt`, `repl`, `deps`. There is no `roc update`: to update the platform or a package, edit its URL (it contains a content hash).

## basic-cli 0.29.0

The platform source is cached at `%LOCALAPPDATA%/roc/packages/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC/`. Look APIs up there; the doc comments are good. `Request` and `Response` come from the `roc-lang/http` package (in the header of `src/main.roc`), which basic-cli doesn't re-export.

APIs for planned features: `Tty.enable_raw_mode!` + `Stdin.bytes!` (single keys). Commands (`adapters/Shell.roc`): `Cmd.new(...).stdin(Null).stdout(Pipe).stderr(MergeWithStdout).manage_tree(True).spawn!()`, then `child.read!(Duration.seconds(1))` returns a piece, `Err(EndOfInput)` when done (then `wait!` for the status), or `Err(CmdErr(err))` with `err == IOErr(TimedOut)` after a quiet second; `close!` kills. `Cmd.Output` fields (`.status`) are readable. `System.target!().os()` is `Windows`, `MacOS` or `Linux`; `Cmd.check_available!` checks a program or a path; `Monotonic.elapsed!` for durations; `Str.from_utf8_lossy`. Time: only `Utc.now!()` and `.to_iso_8601()`; there is no local time zone.

Ctrl+C: after `Signal.catch!([Interrupt])` (in `main.roc`), Ctrl+C makes the running blocking call return `Interrupted`: `send_streaming!` before the headers, a body chunk, `Stdin.line!`, `Sleep.millis!` (returns at once; after `Signal.poll!()` the next sleep runs normally). It stays pending until `Signal.poll!()`, and meanwhile _every_ blocking call fails with `Interrupted`, `Stdout`/`Stderr` writes included (a `?` on one then ends the program). So `HttpTransport`, `Clock.sleep!`, `Shell.run!` and `Read.line!` acknowledge it right where they return `Interrupted`, and `Repl` polls before each prompt for one pressed at any other moment. In a console, Ctrl+C also reaches parent processes: `task` kills nido (`task: Signal received`), so try Ctrl+C with `dist/nido.exe` run directly.

SQLite (`pf.Sqlite`, verified with a throwaway app): `Sqlite.open!(Path.utf8("x.db"), {})` returns `Try(Db, [Interrupted, SqliteErr(Err)])` and creates the file (`ReadWriteCreate` default). `db.execute_script!(sql)` runs schema and pragmas (`PRAGMA journal_mode = WAL`, `PRAGMA foreign_keys = ON`, `PRAGMA user_version = 1`) and discards rows; `execute!` rejects statements with result columns (`ReturnsRows`), so `INSERT … RETURNING id` goes through `query_one!` (works), or `SELECT last_insert_rowid()` after `execute!`. Query literals bind `${String(x)}` and `${Integer(n)}`; `Sqlite.Query.new(sql, [String(x), Integer(n)])` builds one at run time with `?` placeholders. `query_one!`/`query_all!` take `Sqlite.Decoder` values; record decoders are `{ id: Sqlite.Decoder.i64("id"), title: Sqlite.Decoder.str("title") }.Sqlite.Decoder`, and `Decoder.str("x").nullable()` gives `Try(Str, [Null])` when all its columns are NULL. Read `PRAGMA user_version` with `query_one!("PRAGMA user_version", Sqlite.Decoder.i64(0))`. `U64`/`I64` convert with `.to_i64_try()` / `.to_u64_try()`. Errors: `Interrupted` (acknowledge with `Signal.poll!()`), `SqliteErr(err)` (`err.to_str()`), `Closed`, `NoRows`, `TooManyRows`, `BadRow(err)`; `transaction!` adds the body's errors to its own union. `Json.to_str`/`Json.parse` handle `List(Str)` and records with `U64`. `List.first()` returns `Try(_, [ListWasEmpty])`.

Idle timeouts: a `Timeout` while reading the body leaves the response usable (a new `chunks()` continues); one while waiting for the headers loses the request.

Environment: `Env.dict!()` returns `List((OsStr, OsStr))`; `OsStr.to_str_try()` keeps UTF-8 and `.display()` is lossy. A module import can be aliased (`import pf.Env as PlatformEnv`). Random: `Random.seed_u64!()` returns `Try(U64, [RandomErr(IOErr)])`.

For single keys or a line editor, [roc-ansi](https://github.com/lukewilliamboswell/roc-ansi) 0.14.0 (`ANSI.parse_raw_stdin`) is written for Roc 0.1.0.

## Roc 0.1.0: verified facts

Most material online uses older syntax. Avoid `when ... is`, `List Str`, `f arg` and `\x ->`. Docs: https://www.roc-lang.org/tutorial/ ; [AllSyntax](https://www.roc-lang.org/examples/AllSyntax/README) is a syntax reference validated with 0.1.0 (its "all module types" link points to the tutorial's Modules section).

- **Modules:** every file `Foo.roc` defines a nominal type `Foo`; only items in its `.{ }` block are exported. Plain functions: `Foo :: [].{ f = ... }`. Type aliases can live in the block too.
- **Imports:** relative to the file (`import ./Foo`, `import ../llm/Chat`), `import pf.Stdout`, `import http.Request`, `import "notes.md" as text : Str` (embedded at compile time). Top level only, no cycles.
- **Nominal types** need `is_eq : _` in their block to use `==`. `Secret :: { key : Str }.{}` is opaque: outside code can only call the methods in its block.
- **Tag unions:** `[Red, Green, ..]` is open to more tags; an alias can name the rest with a type var: `Letters(others) : [A, B, ..others]`, used as `Letters([C])`. A tag can carry several payloads: `Foo(I64, Str)`.
- **Control flow:**
  - A `match` branch that assigns a `var` or uses `return` must be wrapped in `{ }`.
  - `match` handles tuples, string literals, or-patterns (`Ok("/exit") | Err(EndOfInput)`), guards and patterns inside tag payloads.
  - Code after `while True { ... }` is unreachable; return from inside the loop. There is no `continue`.
  - `for x in list { ... }` and `var $x` work in effectful code.
  - `x |> f(y)` passes the value as the first argument (`f(x, y)`), not the last: `"Three" |> Str.concat(" Four")` is `"Three Four"`, and `names |> Str.join_with(", ")` works with `Str.join_with(list, sep)`.
- **Errors:**
  - `?` on a function's last expression is a type error; bind it and return `Ok(x)`, or use `.map_err`.
  - A catch-all `Err(other) => return Err(other)` doesn't narrow: `other` keeps the tags matched above, so forward them one by one.
  - `expr ? Tag` wraps the error in a tag; the right side can also be a lambda: `expr ? |e| Tag(e)`. `effect!(x) ?? {}` ignores an effect's error.
  - `crash "msg"` is an expression of any type (a placeholder); `dbg x` prints `[dbg] ...` to stderr as a statement (`bar = dbg 43` doesn't work yet).
- **Unannotated functions:** a method call on a tag payload (`BadLine(n) => n.to_str()`) fails at call sites that never pass that tag ("type never resolved"). Move it into an annotated helper (`at_line : U64 -> Str`).
- **Generic `==`:** `==` on a type variable (`a`) fails in an annotated function ("doesn't have a is_eq method") unless the signature constrains it with `where [a.is_eq : a, a -> Bool]`; otherwise leave such helpers unannotated.
- **`where` constraints:** `stringify : a -> Str where [a.to_str : a -> Str]` lets an annotated function call a method on a type variable. `where [a.Json.Encodable([])]` is what a generic function needs to pass an `a` to `Json.to_str` (see `Tool.define`).
- **Open error aliases:** `Failure(others) : [Interrupted, ..others]` names shared errors; `Failure([InvalidJson(Str)])` adds to them (see `Llm.Failure`).
- **Closed error unions:** a value typed `[SaveFailed(Str)]` can't be passed where a larger closed union is expected (e.g. `ErrorView.error`); rebuild it in a match: `Err(SaveFailed(msg)) => ErrorView.error(SaveFailed(msg))`.
- **Record update:** `{ ..ports, client: other }` copies a record with fields replaced.
- **Widening through a lambda:** a port typed `[Started(Str), Skipped(Str)] => {}` accepts `|event| on_event!(event)` where `on_event!` takes a larger union (`Agent.Ports.on_tool!`). Only where the value is passed as an argument: a record returned from a function annotated `=> Agent.Ports`, or bound with `ports : Agent.Ports`, is unified field by field instead, and the wider `on_tool!` fails. Leave the builder unannotated (`Session.agent_ports`), and pass its result to `Agent.run!`.
- **Tags are not functions:** write `map_ok(|x| ReadFile(x))`, not `map_ok(ReadFile)`.
- **Closures** can't reassign a `var` of the enclosing function. To keep state across callbacks, pass it in and return it (as `Llm.stream!` does).
- **Ports:** pass functions in a record and call them as `(ports.send!)(req)`; the parentheses are required.
- **Strings:** no `"""` strings; a multiline string is written one line per line, each starting with `\\`, indented under the definition:

  ```roc
  s =
  	\\Line 1
  	\\Line ${x.to_str()}
  ```

  `Str.join_with(list, "\n")` also works (not `list.join_with`). `"\u(1b)"` escapes work. Interpolated values must already be `Str`.
- **Records:** a one-field shorthand record needs a trailing comma: `{ path, }`. An annotated record parameter is closed: passing a record with more fields is a type error, so build one with just the fields. `..rest` in a pattern binds the fields you didn't name as a record, so `{ email: _, ..rest } = person` drops a field. A nominal type destructures directly too: `|NominalTypeRecord.{ x }|`.
- **Default and optional fields:** a nominal record can default a field (`port : U16 ?? 8080`) or mark it optional (`timeout_ms ?: U64`), and you build it without them: `Config.{ host: "localhost" }`. Defaulted fields read as plain `.port` (falling back to the default); optional fields read with `.?timeout_ms`, a `Try(T, [MissingField])` (`Err(MissingField)` when absent).
- **Record builders:** `{ x: Builder.pure(1), y: Builder.pure("a") }.Builder` builds a `Builder({ x, y })` from a nominal `Builder(a)` whose block has `map2`.
- **Reserved words:** `var`, `module`, `imports` and `has` can't be names (e.g. a loop variable).
- **Characters:** `'{'`, `'\t'` are number literals, so `byte == '{'` works on a `U8` from `.to_utf8()`.
- **`break` in a value:** a `match` branch of an assignment may end the loop: `line = match x { A => { break } ... }`.
- **Defaults are inline only:** a record with defaults (`Http.send_streaming!(req, { idle_timeout: NoTimeout })`) must be written in the call; bound to a name first, it's missing the defaulted fields. (This is unlike nominal record fields above.)
- **`roc fmt`** puts a function type back on one line; give a long one a name (`Llm.OnEvent(state)`).
- **Top-level code** outside a module's `.{ }` block reaches the block's items only qualified: `RunCommand.timeout_ms`.
- **Builtins:** there is no `List.range`; `list.set(i, x)` returns a `Try`; `Str.repeat`, `.concat`, `Str.replace_each`, `Str.split_on`, `.contains`, `.keep_if`, `.take_first`, `.count_utf8_bytes()`, `U64.from_str` work. There is no `List.walk`; it is `List.fold(list, init, |acc, x| ...)`, and a `for` loop works too.
- **Numbers:** literals default to `Dec`, also in `var $n = 0` (so `$n.to_str()` isn't `"1"`; write `0.U64`); write `404.U16`, `0.U64` or `0.F64` where needed. `F64` has no `round`; use `x.round_to_u64_try()` (rounds) or `x.to_u64_wrap()` (truncates). `Dec` has `round` and `round_to`. Literals can be hex, octal or binary: `0x5`, `0o5`, `0b0101`.
- **basic-cli:** `IOErr` is nominal; compare with `err == NotFound`, describe with `err.to_str()`. `Path.type!` gives `IsFile` / `IsDir` / ...; `Path.list!` returns full paths, so get names with `Path.display(Path.filename(p) ?? p)`. Http failures arrive as `HttpErr(Other(bytes))`; on Windows a refused connect can read `client error (Connect)` (mapped to `Unreachable` in `HttpTransport`).
- **JSON:**
  - `Json.parse` / `Json.to_str` are built in. Unknown fields are ignored; a missing field fails.
  - A field that may be missing or `null` decodes as `Try(Try(T, [Null]), [Missing])` (`Chat.Field(T)`); `value_or` in `Chat.roc` picks a default. A `null` in a field you don't decode is ignored. When decoding, a default (`T := { content : Str ?? "" }`) works for a missing field but fails on `null` ([roc#13616](https://github.com/roc-lang/roc/issues/13616); the maintainer plans `Try(_, [Null, Missing])` later).
  - For JSON decoding, a default needs a nominal record with `is_eq : _` and `parser_for : _` (each on its own line); defaults aren't allowed in structural records. Declaring and building the record (`port : U16 ?? 8080`, `Config.{ host: "localhost" }`) needs neither.
  - Differently shaped objects can't share one list: encode each with `Json.to_str` and join the array by hand.
- **Tests:**
  - `task test` runs the `expect`s of all modules imported from `main.roc`. Check through `main.roc` too; checking a nested module alone can fail to resolve its imports.
  - An `expect` inside a function (e.g. `main!`) is checked during a normal run too, so it must hold when the program starts; top-level `expect`s run only under `roc test`.
  - To try effectful code, write a throwaway app inside `src/` (apps can't import above their folder) and delete it afterwards.
- **Streams:** `Stream` is a builtin; consume one with `for! item in stream { bytes = item? ... }` and map it with `.map`. A `Stream` can live in a port's types (`Transport.Chunks`). `Http.send_streaming!(req, { idle_timeout: NoTimeout })` returns at the headers; `response.chunks()` yields the body, `response.read_to_end!(NoLimit)` the rest.
- `roc fmt` indents with tabs.
