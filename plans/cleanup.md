# Cleanup: a codebase that is a joy to read

## The idea

nido already has a beautiful idea: a nest of rings, ports between them, one word
per concept, one voice. The inner rings mostly live up to it. The outer ring does
not yet: `cli/` holds the longest functions, most of the repetition and a good
part of the decisions.

So this is not a redesign. It is **making the code as simple as its own
diagram**. Six principles decide every question below:

1. **One home per idea.** A rule, a word or a sentence is written once.
2. **The shape shows the story.** Folder names, file names and function names
   alone should explain what nido does.
3. **Decide, then do, then say.** The core decides (a pure function with
   `expect`s), a port does, a view says; a command only orders the three.
   A function does one of the three.
4. **Same things look the same.** Nine tools read like nine verses of one song;
   so should seven commands.
5. **Less, not more.** A new module must remove more than it adds.
6. **A value holds what must agree.** A conversation, its saved row and whether
   it is on the active endpoint: one value, so nothing can find them apart.

## What is already beautiful (leave it alone)

- The rings, and a linter that guards them.
- Ports as small records of effects, finished adapters, one composition root.
- `Tools.Action` as a tag union. Adding a tool touches six places, but the
  compiler finds every one. That is worth more than fewer lines.
- `Transport`, `Sse`, `Glob`, `Read`, `Clock`, `Random`, `Project`: short, one
  purpose, nothing to remove. They are the standard for the rest.
- `Agent.decide` and `Server.load_step`: the decision is a pure function with a
  tag for each answer, and the loop only acts on it. This is the house style at
  its best; most of this plan applies it elsewhere.
- Tests under the code they test.

## What gets in the way

Measured on `src/`, tests excluded. 14 functions are longer than 50 lines; the
longest are:

| Function                | Lines | Why it is long                               |
| ----------------------- | ----- | -------------------------------------------- |
| `Repl.run!`             | 257   | every command inline, 9 loose `var`s         |
| `TranscriptStore.save!` | 105   | two hand-aligned column lists, error mapping |
| `Setup.provider!`       | 92    | connects by hand                             |
| `Repl.resume!`          | 90    | connects by hand                             |
| `Tools.perform!`        | 90    | the same `Done` record for every tool        |
| `Llm.stream!`           | 77    | the event loop is written twice              |
| `Setup.ask!`            | 75    | connects by hand                             |

### 1. State is scattered

`Repl.run!` carries `$display`, `$env`, `$api_key_env`, `$active`, `$default`,
`$conversation`, `$session`, `$ready` and `$store_warned`. The block that saves
and copies two of them back appears five times. Each command must remember which
ones to update, and nothing checks that it did.

### 2. "Go to a provider" is written four times

`Repl.new_session!`, `Repl.resume!`, `Setup.provider!` and `Setup.ask!` each do:
override, URL, auth headers, endpoint, model list. `Provider.target`
already does the first three, and only `new_session!` uses it. It also
contradicts architecture.md, which says `cli/` decides nothing.

### 3. Small helpers have several homes

| Idea                                 | Written in                                           |
| ------------------------------------ | ---------------------------------------------------- |
| split a path into clean segments     | `Tool` (twice), `Tools`, `Glob`, `MovePath`, `Files` |
| `[Showing … of …. Use offset: …]`    | `Grep`, `FindPath`, `ListDir`                        |
| offset argument, at least 0          | `Grep`, `FindPath`, `ListDir`                        |
| count lines of a text                | `WriteFile`, `DeletePath`                            |
| `\r\n` to `\n`                       | 8 places                                             |
| shown path and size of a deletion    | `DeletePath`, and again in `ToolView`                |
| host of a URL                        | `Provider`, `View`                                   |
| `allow` / `ask` / `deny` as words    | `Config`, `Transcript`, `View`                       |
| `1 file`, `2 files`                  | one function per noun, in 8 modules                  |
| SQLite error to `StoreErr`           | 8 matches in `TranscriptStore`                       |
| `TransportErr`, `BadStatus`, … lists | 3 types in `Llm`, 2 more in `Server`                 |

### 4. Some names say two things

- **session id** is both the provider's `ses_…` text and the database number. In
  `sessions.db`, the column `session_id` means one in `sessions` and the other
  in `messages`.
- **`Provider.Loaded`** is documented as "what nido talks to now", but `Repl`
  stores the _configured default_ in it, and passes it on as `now`.
- **`Checked`** means a different thing in four tools.
- **Cancelled** is spelled `canceled!` in one place.
- `Provider.missing_key` returns `Ok(name)` when the key _is_ missing.

### 5. Comments and strings that drifted

- `Tool.Spec` documents `› read a.roc`; the glyph is `▸`.
- `View.waiting` documents `(Ctrl+C to quit)`; it says "to change settings".
- `No llama.cpp server at …` ends with a period as an error, without one while
  waiting. The other providers have it in both.
- `find_path` pages say "Showing matches", though they list files.
- Errors go to stdout in `Repl.resume!` and `new_session!`, to stderr in
  `Setup` and `Start`.
- `HttpTransport.client` takes a `base_url` and ignores it.

### 6. The docs tell the same story three times

`features.md`, `behavior.md` and `architecture.md` overlap, so one change needs
three edits. `behavior.md` has paragraphs up to 1,800 characters long.

## The target

### The diagram

The picture in architecture.md stays. A second one shows a line of input on its
way through; today it can't be drawn, because `Repl` is most of the boxes:

```
  you type                                                         nido prints
     │                                                                    ▲
     ▼                                                                    │
╭─ Read ─╮   ╭─ Input ─╮   ╭─ Repl ───╮   ╭─ commands/ ─────────╮   ╭─ views/ ─╮
│  line  │──▶│ command │──▶│ dispatch │──▶│ World,State ⇒ State │──▶│   text   │
╰────────╯   ╰─────────╯   ╰────┬─────╯   ╰──────────┬──────────╯   ╰──────────╯
                                │ a message          │                    ▲
                                ▼                    ▼                    │
                          ╭─ Session ─╮         ╭─ Server ─╮              │
                          │  a turn   │         │  a model │              │
                          ╰─────┬─────╯         ╰──────────╯              │
                                ╰──────────── events ─────────────────────╯
```

Two diagrams, two questions: what sees what, and where a line of input goes.

### The folders

Only `cli/` changes shape; `agent/` gains three small modules.

```
src/
  main.roc
  llm/                 unchanged
  agent/
    Agent  Session  Server  Prompt  Transcript  Tools  Tool  Glob
    Text.roc           lines, counts, shortening, line endings, comparing
    ProjectPath.roc    segments, inside the project, writable, same file
    Page.roc           offset, `[Showing … of …]`, past the end
    tools/             unchanged
  config/              unchanged
  cli/
    Repl.roc           the loop: read, dispatch, repeat
    State.roc          the loop's records: World, State, Open, Default
    Start.roc          from launch to the first prompt, retry included
    Read.roc           one line in
    Print.roc          text out: the only writes to stdout and stderr
    Input.roc          the command table, and what a line means
    Pick.roc           the question loop, and the numbered list on top of it
    Approve.roc        the question before a change
    commands/          one per slash command, each `World, State => State`
      StartSession  SwitchModel  SwitchProvider  ConfigureSetup
      ChooseTools  ShowContext  ResumeSession
    views/             pure text
      Style  Ansi      colors, glyphs, block, rail, heading; escape codes
      ChatView  ToolView  ListView  ErrorView
      View             start-up, help and what commands say
  adapters/            unchanged
```

`agent/tools/` and `cli/commands/` now mirror each other: what the model can do,
and what the user can do. Commands are named like tools, verb first, in the
order `/help` lists them.

### The loop

`State` is what can change, each fact once. Values that must agree are one value.

```roc
## Everything that can change while nido runs.
State : {
	active : Session.Active,
	open : Open,
	default : Default,
	display : Config.Display,
	env : Env.Map,
	store_warned : Bool,
}

## The open conversation and what is known of it. `saved` is `Ok(number)` once
## it has a row. `Away`: a resume could not reach its provider and model, so
## nothing is sent until the user switches.
Open : {
	conversation : Session.Conversation,
	saved : Try(U64, [Unsaved]),
	place : [Here, Away],
}

## The configured default in `nido.conf`: the provider, URL and key override
## there, and its preferred model. They change together.
Default : {
	configured : Provider.Configured,
	preferred : Try(Str, [Unset]),
}
```

- `active` is always an endpoint that worked. After a failed resume it is the
  previous one, so `Away` belongs to the conversation, not to the endpoint.
- `Here` means the open conversation is on `active`. The type can't promise
  that, so only the transitions in `State` set `place`, with `expect`s.
- `store_warned` belongs to the run: `/new` replaces `Open` and must not repeat
  the warning.
- The key override lives only in `Default.configured`.

`World` is what never changes: the two save ports and the store. The other
ports are in `active`.
A command is `run! : World, State => State`. Cancelled or failed, it returns the
state it got, having said why; one that succeeds has saved what its returned
state says. Saving the conversation happens in one place, `State.moved!`, when
the conversation before and after differ; it returns the state with `saved` and
`store_warned` up to date.

`Start` returns the first `State`, not an `Active`: the loop starts with a
value and never assembles one. `State` is also the only module that changes
it; a command names what happened — `State.switched`, `State.following`,
`State.replaced` — instead of writing `{ ..$state, … }`, and `State.moved!`
settles the save. `place` and `saved` are kept by those transitions and
nowhere else.

Then the loop reads like the help text:

```roc
$state =
	match Input.command(line) {
		Empty => $state
		Quit => break
		Help => show!(View.help, $state)
		New => StartSession.run!(world, $state)
		Model => SwitchModel.run!(world, $state)
		Provider => SwitchProvider.run!(world, $state)
		Setup => ConfigureSetup.run!(world, $state)
		Tools => ChooseTools.run!(world, $state)
		Context => ShowContext.run!($state)
		Resume(which) => ResumeSession.run!(world, $state, which)
		Unknown(word) => show!(View.unknown_command(word), $state)
		Message(prompt) => ask!(world, $state, prompt)
	}
```

`show!` is the loop's one helper: print the block, keep the state. `ask!` is the
turn, not a command.

The commands live in one table, `Command.all` in `Input.roc`: the word, its line
in `/help` and its tag. Parsing and `/help` both read it, as `Tools.all` serves
the tools. A `match` can't list its own tags, so the compiler would not notice a
command missing from the help; with the table, a forgotten command can't be
typed either. The compiler still checks the branch in `Repl`. `/resume <id>` is a
prefix row: the table holds `/resume` and the tag's payload, and
`Input.command` reads the number after it; the `Ctrl+C/D` row stays beside the
table.

`place` replaces `$ready` and `on_endpoint`. It can't be derived by comparing
provider and model: a resume onto the _same_ pair with the server down is `Away`
too, and must not send.

### One way to a provider

```roc
## Where a provider would talk: its URL and auth headers. Pure.
Provider.target : Configured, Profile, Env -> Try(Target, [MissingKey(Str)])

## The endpoint's models, asked once.
Server.reach! : Session.Ports, Provider.Target => Try(Reached, Llm.ListErr)
```

Each flow settles who it is talking to — `/provider` picks the provider (and asks
for a missing key), `/resume` takes the saved provider — then builds a target.
Three flows then `reach!` it once; `/setup` and the first start wait for
llama.cpp, so they keep `Server.connect!` and share only `target`.

The picker shows a list it is given instead of asking `/models` itself; today
`/new` fetches twice when it falls back to a pick. So whoever opens the picker
fetches first: `/model` asks the active endpoint, and `Start` asks again after a
failed load, or the statuses would be stale. An empty list is still the error
`NoModels`.

After the models are listed, the flows part and stay apart:

| Flow        | After the models are listed                                          |
| ----------- | -------------------------------------------------------------------- |
| `/new`      | the preferred model or a pick, then select                           |
| `/model`    | a pick, then select; it needs no target                              |
| `/provider` | a pick, then select                                                  |
| `/setup`    | the display questions, then the current model or a pick, then select |
| `/resume`   | the saved model must be listed; nothing is loaded                    |

### One question loop

`Picker.pick!`, `Resume.pick!` and `Setup.option!` each keep a copy of the same
`while True { Read.line! … }`: ask, parse, say "not listed", ask again. Only the
loop is shared:

```roc
## What came back from a question. `Empty` is Enter, `Left` is Ctrl+C or Ctrl+D.
Answer(a) : [Chosen(a), Empty, Left]
```

`Pick.ask!` takes a prompt and a parser of one line. What `Empty` and `Left`
mean stays with the caller, because it differs: in `/setup` and `/tools` Enter
keeps the current value and goes on, in `/model` and `/resume` it cancels, and
the first model picker asks again. A garbled line cancels a setup question but
asks again in a picker; keep that too, or settle it in slice 11.

`Approve` keeps its own loop: it erases the answered line, asks again without a
word, and Ctrl+C there stops the turn.

### One list of transport errors

```roc
## What can go wrong with any request; each call adds its own.
Failure(others) : [Unreachable(Str), TransportErr(Str), BadStatus(U16, Str), Interrupted, ..others]

ListErr : Failure([InvalidJson(Str)])
SelectErr : Failure([InvalidJson(Str), LoadFailed(Str)])
```

`View.error` stays unannotated. It also words config and `.env` errors, and a
closed union can't be passed where a larger one is expected (roc-0.1.md).

## House style

To add to "A module's shape" in architecture.md. Rules marked ● go into `task lint`.

- ● **A function fits on a screen:** at most 50 lines. Two paragraphs with a
  comment between them are usually two functions.
- ● **Only `Print` writes** to stdout or stderr inside `cli/`, cursor moves
  included (`Print.clear!` owns `Ansi.clear_screen`). This also retires about
  80 trailing `?? {}` there. (`Read` prints its prompt through it.)
- ● **Lint `bench/` too;** today it is only checked and tested.
- ● **The module tree in `architecture.md`** and `src/` name the same files.
- **`cli/` decides flow, not rules.** It chooses which port to call and when
  to print; a rule lives in the core, pure and tested. `architecture.md`'s
  "decides nothing" becomes "decides only the order".
- **In `cli/`, words live in `views/`:** a command names an outcome, a view words
  it. The command table is the one exception; it is a catalogue. Tool notes and
  adapter messages stay where they are.
- **What a run remembers is in `State`,** never in a loose `var`. A `var` that
  builds up a value inside a function is fine.
- **Same things, same shape:** tools export the same names in the same order;
  commands export `run!`, and more only when another module needs it.
- **A rule is a pure function with `expect`s.** Any agreement two values must
  keep (`place`, `endpoint_changed`, `same_place`, `Server.start`) lives in
  one tested helper; effectful code only calls it and prints.
- **Happy path at the left edge.** Prefer `x = f(y) ? |e| …` over a `match`
  whose first branch is `Ok(v) => v`.
- **Blank lines separate thoughts:** after a guard clause, before the result.
- **No abbreviations past three lines of scope:** `write.path`, not `w.path`.
- **A comment says why;** a contract says what the name can't. Text repeated
  from another module is a link waiting to rot.
- **Name repeated shapes:** `List((Str, Str))` is `Headers` or `Env.Map`.
- **One state, one type.** Two values that must agree are one value, and a
  `Bool` is a yes or no, not a remembered fact that two other fields imply.
- **A module is one noun.** A file whose functions serve several nouns is a
  drawer; `Text` is the one to watch.
- **One order everywhere.** Commands keep one order in `Command` tags,
  `Command.all`, `commands/`, `/help`, behavior.md and the tests: `/new`,
  `/model`, `/provider`, `/setup`, `/tools`, `/context`, `/resume`, `/help`,
  `/exit`.
- **`Err` is the absence, `Ok` is the thing.** `missing_key` becomes
  `key_needed : … -> [Needed(Str), Settled]`.

Words to add or settle in the table: **State**, **World** (what a run keeps
unchanged; reword "adapters/ the world" so the word means one thing),
**Open**, **Default**, **Active** (the running endpoint), **Profile**,
**Here** / **Away**, **Target**, **Configured** (the default in `nido.conf`,
against **Active**), **session number** (the database id) against **session
id** (`ses_…`), **Command** (what the user can do, as **Tool** is what the
model can do), **Answer** (what a dialog returned).

The words table also records the one mismatch the schema keeps: in `sessions.db`,
`sessions.session_id` holds the provider's `ses_…` text while
`messages.session_id` holds the session number. The column can't be renamed;
in code the field is `session_number`, so only `TranscriptStore` knows the
column's name.

## The slices

Each leaves nido working, passes `task fmt`, `task check` and `task test`, and is
small enough to read in one sitting before you commit it. Only slice 4 (a fix)
and slice 11 (the voice) change what nido prints. In the others every existing
`expect` on a string must pass **unedited**; only its module name may change.

**0. A safety net.** `Setup`, `Start`, `Picker` and `Resume` have no tests, and
`Repl` has a handful. Before moving them, record a transcript through piped
stdin, as `bench/` already does: `/help`, `/context`, `/model`, `/provider` and
cancel, `/setup`, `/tools`, `/new`, `/resume`, `/exit`. Compare it after each of
slices 3 to 10, and keep the recording and its replay in `bench/` behind a
`task transcript`, so it guards the voice after the cleanup too. It needs a build
and a llama-server with a loaded model, since nido waits for `/models` at the
start, but no generated answer. Run it in a temporary project, and replace what
varies (folder, URL, times, model names). Ctrl+C can't be piped; try it by hand
with `dist/nido.exe`.

**1. True words.** Fix the drifted comments, `canceled!`, `Provider.Loaded` →
`Configured`, `missing_key`, the unused `base_url`, abbreviations. No logic.

**2. One home per helper.** Add `Text`, `ProjectPath` and `Page`; delete the
copies in the table above. `Text` is the one new home that could become a
drawer: keep only helpers that serve one noun, and leave one about something
else (a display, a file's bytes) with that something. `ToolView` uses
`DeletePath.shown_path` and `size`. One permission word table, next to
`Tool.Permission`. Keep the differences that are meant: `Grep` hides `.git` and
`.env`, `FindPath` only `.env`.

**3. Quiet output.** Add `Print` with `block!`, `line!`, `status!`, `error!` and
`clear!`; it owns every write, cursor moves included. Errors keep their current
stream for now; slice 11 settles it.

**4. A way back from a failed resume.** A bug, fixed on its own before the
provider work and the state move. Resume a session saved on the active provider
and model while its server is down: `$ready` turns False. Once the server is
back, `/model` and `/provider` answer "Already using …" for the same choice and
leave it False, though the refusal says to use them. Reproduce it first. Neither
function sees `$ready` today, so pass the away fact in — or a pure `same_place`
helper, which is what the new `expect` tests — and let both treat such a
conversation as elsewhere: picking the same model or provider connects again
and makes it ready.

`/setup` has the same dead end when the provider and URL stay the same: `ask!`
reaches the server, but `change!` returns `active`, `moved` is false and `$ready`
stays False. It becomes a way back too, but only when the server answered and the
conversation's provider, URL and model are the active ones; an `Away`
conversation from another pair stays away. The recorded transcript has no failed
resume, so the `expect` is this fix's guard. Update behavior.md.

**5. One way to a provider.** `Provider.target` takes a profile, `Server.reach!`
joins it, and the flows use them for their first half. `Picker.pick!` takes the
listed models; its callers fetch them, `Start` again after a failed load. What
follows stays with each flow, still in its old file.

**6. One state.** Introduce `State` and `World` as above;
`Repl.run!` keeps its branches but updates one value. `Repl.start!` and its
retry loop move into `Start.roc`. The five save blocks become one. `place`
replaces `$ready` and `on_endpoint`, set only by `State`'s tested transitions.

**7. Commands.** Move each branch into `cli/commands/`, verb first and in the
order of `/help`: `StartSession`, `SwitchModel`, `SwitchProvider`,
`ConfigureSetup`, `ChooseTools`, `ShowContext`, `ResumeSession`. Pure moves, best
reviewed with `git diff --color-moved`. `Setup.roc` dissolves into them; `Start`
runs the first setup with the questions of `ConfigureSetup`. Then add
`Command.all`, read by `Input.command` and `/help`, with an `expect` that runs
each row's word through `Input.command` and gets its tag back.

**8. One question loop.** Add `Pick.ask!` and `Answer`, and put the numbered
lists on it. `Picker.roc` and `Resume.roc` go; `Approve` stays.

**9. The views.** Split `View` into `views/`: `ChatView`, `ToolView`, `ListView`,
`ErrorView` and `Style`, with `Ansi` as the escape codes under it. `View` keeps
start-up, help and what commands say. Pure moves again.

**10. The long functions inside.**

- `Llm.stream!`: one `step!` for an event, used by the loop and the ending.
- `Tools.perform!`: a `done(result, note)` helper, since only `read_file` sets
  `read`; today `read: Err(NotRead)` is written out in every other branch.
- `Tool.define(name, rules, properties, required)` for the JSON envelope each
  tool repeats. The definitions sent to the model must stay byte-identical.
- `TranscriptStore`: one error mapper, and columns named next to their values.
- `main!`: load everything in one function, print a failure in one place.
- `Failure(others)` for the error lists.

**11. The voice.** The missing period and errors always on stderr for the user,
"Showing files" for the model. `bench/Parse.roc` matches the exact colored
prompts and tool lines, so check it with each string, and record the transcript
again.

**12. The docs.** One question per file, nothing said twice:

| File              | Answers                     | Change                                                                             |
| ----------------- | --------------------------- | ---------------------------------------------------------------------------------- |
| `README.md`       | what is it, how do I start? | same length; the ring diagram joins it                                             |
| `architecture.md` | how is it built, and why?   | the second diagram, what `cli/` decides, the new words and rules                   |
| `behavior.md`     | what exactly does it do?    | paragraphs become short lists, one per command and tool                            |
| `features.md`     | what is missing?            | becomes `roadmap.md`; what exists is in `behavior.md`                              |
| `plans/`          | what is being built now?    | finished plans go; their decisions move to architecture                            |

Each new lint rule lands with the slice that makes the code follow it, so none
needs a waiver; the module tree's rule lands here.

## Verified, and still to try

Checked against Roc 0.1.0 while writing this:

- The baseline is green: 811 tests in `src`, 38 in `lint`, 43 in `bench`.
- Passing a state record through effectful functions in a loop works.
- `Failure(others)` works as an alias with extra tags. Forwarding an error into
  the larger union still needs one branch per tag.

Try in a throwaway app before relying on it:

- `Tool.define` with a differently shaped `properties` record per tool. If the
  types refuse, keep the envelope written out.
- One error mapper for SQLite calls whose error unions differ. If they don't
  unify, two mappers (rows and no rows) still replace eight matches.
- `Command.all` as a table of words, help lines and tags, read by `Input.command`.

## Not doing

- No tool plugin system, no records of closures instead of `Action`.
- No shared engine for `.env` and `nido.conf`: they look alike, but one takes
  the last value and quotes, the other the first and neither.
- No new features and no change to the database schema. Renaming the column
  `session_id` would strand existing `sessions.db` files; the code gets the
  clear name, the column keeps the old one.
- No shortening for its own sake. If a slice doesn't read better, drop it.

## Done when

- The folder tree alone explains nido to someone who has never seen it.
- `Repl.roc` fits on two screens, and no function passes 50 lines.
- `State` holds each fact once; values that must agree are one value.
- Each row of the "several homes" table has one home.
- In `cli/`, words live in `views/`, and one loop asks every numbered question.
- Adding a command means one file, one tag, one row in `Command.all` and one
  branch in `Repl`.
- Both diagrams are true without a footnote, and `architecture.md`'s tree
  passes the lint.
