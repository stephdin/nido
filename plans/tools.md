# Plan: write_file, edit_file, run_command and approval

The tools that change things, and how you approve them. Not started yet. The flow is the uncertain part, so build it first with one tool and try it for real.

## One tool call

1. **The model asks for a tool call.** If its tool is set to `allow`, it just runs (the default for `read_file` and `list_dir`). If it is set to `deny`, it never gets here (see Settings).
2. **nido shows what would happen,** from what the model sent:
   ```
   › write src/hello.roc  (new file, 12 lines)
       1  app [main!] { pf: platform "…" }
       2
       3  main! = |_| Stdout.line!("hi")
       …
   › edit src/cli/View.roc
     - prompt = "${accent("›")} "
     + prompt = "${accent(">")} "
   › run  roc test src/main.roc
   ```
3. **One short question:**
   ```
   allow?  y yes · n no · a always (this session)
   ```
   Anything else, an empty line included, asks again, so a stray Enter never approves.
4. **A denial gets a reason.** After `n`, nido asks `why? (Enter to skip)` and sends the reason to the model, e.g. "The user denied this: use the tests folder instead." A denial then steers instead of ending in a dead end. Without a reason the result is "The user denied this."
5. **Ctrl+C at the question** denies the call and stops the turn, like Ctrl+C during an answer.

## Decisions

- **"Always" lasts for this session,** for that tool, and isn't saved. Saved rules come from the settings (below), so nothing sticks by accident. Finer rules for `run_command` ("always `roc test`") can come later.
- **Line input first.** `y`, `n` or `a` plus Enter work with `Stdin.line!` today. Single keys with raw mode (`Tty.enable_raw_mode!`, roc-ansi's `parse_raw_stdin`) can come later without changing the flow; Enter as "yes" could be reconsidered then.
- **Previews:**
  - `write_file`: the first ~10 lines, plus "(new file)" or "(replaces 40 lines)".
  - `edit_file`: the old and new text as `-` / `+` lines.
  - `run_command`: the command and the folder it runs in.

## Settings (part of /setup)

Every tool has one of three settings, including the read-only ones:

- `allow`: runs without asking.
- `ask`: the flow above.
- `deny`: never runs. Leave the tool out of the tool definitions sent to the model, so a small model doesn't try it at all. If it calls the tool anyway, the result is "This tool is turned off."

Defaults: `allow` for `read_file` and `list_dir`, `ask` for `write_file`, `edit_file` and `run_command`. Stored in `nido.conf`:

```
approval.read_file = allow
approval.list_dir = allow
approval.write_file = ask
approval.edit_file = ask
approval.run_command = ask
```

`/setup` (`cli/Setup.roc`) asks for these, as numbered lists like the other settings. Until then everything uses the defaults.

## Architecture

- **New port `approve!`** in `Session.Ports`. The CLI implements it: print the preview, read the answer.
- **The decision is pure.** `Agent` decides whether a call needs asking from the tool, its setting and what was allowed this session, then calls `approve!` before `run_tool!`.
- **Previews are View text,** pure and tested.
- **Denied calls still get a tool result** (AGENTS.md rule: never empty).
- **Each tool is its own module** in `agent/tools/` (`definition`, `parse`, `result`), as AGENTS.md describes.
- **`Tools.definitions`** takes the settings, so it can leave denied tools out.

## The tools

- **`write_file`** `{ path, content }`: creates or replaces a file. Same path rules as today (`PathArg`). Port: `Path.write_utf8!`.
- **`edit_file`** `{ path, old_text, new_text }`: replaces text that must occur exactly once. Errors for the model: not found, found several times (add more surrounding lines).
- **`run_command`** `{ command }`: `Cmd.capture!` with a timeout, output cut off like `read_file`. Decide whether commands run through `cmd /c` or bash on Windows.

## Order

1. `write_file` with `y` / `n` only, every call asked, no settings. Try the flow.
2. `a` (always this session) and the denial reason.
3. `edit_file` and `run_command`, reusing the flow.
4. Saved `allow` / `ask` / `deny` per tool with `/setup`.
