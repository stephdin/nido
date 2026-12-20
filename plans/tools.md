# Plan: write_file, edit_file, run_command and approval

The tools that change things, and how you approve them. Steps 1 to 4 are done. Left: the later ideas below (read before edit, output limit, finer rules for `run_command`). The flow is the uncertain part, so build it first with one tool and try it for real.

## One tool call

1. **The model asks for a tool call.** If its tool is set to `allow`, it just runs (the default for `read_file` and `list_dir`). If it is set to `deny`, it never gets here (see Settings).
2. **While the call streams in,** the status line shows the tool and the size of its arguments so far: `writing a tool call · write_file · 3.2 kB`. A long `write_file` would otherwise look like a hang behind `thinking…`.
3. **nido checks the call before asking.** It parses the arguments, checks the path and reads the file. A call that can't work (bad JSON, path not allowed, `old_text` not found) goes back to the model as an error, without a question. You only see calls that would work.
4. **nido shows what would happen** (instead of the usual `› reading …` line):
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
5. **One short question:**
   ```
   allow?  y yes · n no · a always (this session)
   ```
   Anything else, an empty line included, asks again, so a stray Enter never approves.
6. **A denial gets a reason.** After `n`, nido asks `why? (Enter to skip)` and sends the reason to the model, e.g. "The user denied this: use the tests folder instead." A denial then steers instead of ending in a dead end. Without a reason the result is "The user denied this. Don't try it again; ask the user what to do instead." (a bare "The user denied this." made a 1.7B model retry as if the tool had failed).
7. **Ctrl+C at the question** stops the call and ends the turn as `Interrupted`, like Ctrl+C during an answer (dim `Interrupted.`).

## Several calls in one reply

Each call that needs asking gets its own preview and question, in order. Every call gets a tool result in the history, run or not (the chat template expects one per call id).

- **After `n`,** the remaining calls are skipped: "Not run: the user denied an earlier call." They usually depend on the denied one, and the reason changes the model's plan anyway. Each shows as a dim `› skipped edit b.roc` line.
- **After Ctrl+C,** the current call gets "The user stopped this.", the remaining ones "Not run", and the turn ends.

## Decisions

- **"Always" lasts for this session,** for that tool, and isn't saved. `/new` resets it; `/model` and `/setup` keep it. Saved rules come from the settings (below), so nothing sticks by accident. Finer rules for `run_command` ("always `roc test`") can come later.
- **Line input first.** `y`, `n` or `a` plus Enter work with `Stdin.line!` today. Single keys with raw mode (`Tty.enable_raw_mode!`, roc-ansi's `parse_raw_stdin`) can come later without changing the flow; Enter as "yes" could be reconsidered then.
- **Previews:**
  - `write_file`: the first ~10 lines, plus "(new file)" or "(replaces 40 lines)".
  - `edit_file`: the old and new text as `-` / `+` lines.
  - `run_command`: the command and the folder it runs in.
- **Cut-off arguments.** If the model hits its output limit inside a tool call, the JSON is incomplete. The result says: "The arguments were cut off. Write large files in smaller parts."
- **Where change tools may write:** inside the project (`PathArg.check`), but never into `.git/` or `nido.conf` ("Path not allowed: nido.conf is nido's own configuration."). Otherwise the model could change its own `url` or `approval.*` rules. Reading them stays allowed. Missing folders are created (`Path.create_all!`).
- **Line endings.** `edit_file` matches with `\r\n` read as `\n`, then writes the file back in its own style; the new text gets the file's line endings too. `write_file` keeps an existing file's style; new files get `\n`. Models rarely send `\r`, so exact bytes would fail on every multi-line edit of a CRLF file. Whitespace stays exact: a loose match could hit the wrong spot.
- **Later idea:** refuse to overwrite or edit a file the model hasn't read in this conversation (as Claude Code does). Not needed while every change is previewed; worth it once `allow` exists (step 4 of Order).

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

Open (decide when step 4 comes; trying steps 1–3 may change the answers):

- **How `/setup` asks for five tools.** Five more lists on every `/setup` gets tedious. Maybe one approval screen listing the tools with their setting, where you pick one to change.
- **`deny` and the system prompt.** A turned-off tool must also vanish from the prompt (e.g. no "Commands run in bash" without `run_command`), or a small model tries it anyway.
- **`allow` for `run_command`:** offered, for whoever wants to run unasked; the default stays `ask`. Say plainly what it means (in `/setup`, e.g. "any command runs without asking"): a shell can change any file (`echo x > nido.conf`, `sed -i`, a script), so the path rules of the file tools are guardrails against accidents, not security; the approval question is the only boundary. A real fix would be an OS sandbox (a custom platform, see the decisions in docs/architecture.md). Finer rules ("always `roc test`") may come later.
- **A `timeout` setting** for `run_command` (see The tools).

## Architecture

- **Two steps per change tool,** in `Tools`:
  ```
  prepare! : Files, ToolCall => [Invalid(Str), Ready(Action)]   # parse, check the path, read the file
  perform! : Files, Action => Str                               # write, then the result text
  ```
  `Action` is plain data, e.g. `Write({ path, content, existing : [New, Replaces(U64)] })`. `Invalid` becomes the tool result at once. Read-only tools keep `Tools.run!`. The file may change between the two steps; ignored in a single-user CLI.
- **New port `approve!`** in `Session.Ports`:
  ```
  approve! : Action => [Allow, AllowAlways, Deny(Str), Stop]
  ```
  The CLI prints `View.preview(action)`, reads `y` / `n` / `a`, asks `why?` after `n` (`""` if skipped) and maps Ctrl+C to `Stop`. It decides nothing; `Agent` builds the result text for the model.
- **The decision is pure.** `Agent` decides whether a call needs asking (`needs_asking(tool, allowed)`, later with the tool's setting), then calls `approve!` before `perform!`.
- **"Always" is threaded through.** `allowed` is a list of tool names. `Session.ask!` takes it and returns it updated; `Repl` keeps it in a `var` next to `$messages`. (Closures can't keep state in Roc.)
- **Previews and the streaming status line are View/ChatView text,** pure and tested. The status line reads `Reply.tool_calls` from the `Streamed` event; no new event needed.
- **Denied and skipped calls still get a tool result** (the voice in docs/architecture.md: never empty).
- **Each tool is its own module** in `agent/tools/` (`definition`, `parse`, `result`), as docs/architecture.md describes.
- **`Tools.definitions`** takes the settings, so it can leave denied tools out.
- **Protected paths** (`.git/`, `nido.conf`) are a short list in `PathArg`, checked only by the change tools.

## The tools

- **`write_file`** `{ path, content }`: creates or replaces a file. Same path rules as today (`PathArg`), plus the protected paths. Creates missing folders. Port: `Path.write_utf8!`.
- **`edit_file`** `{ path, old_text, new_text, replace_all? }`: replaces text that must occur exactly once, or every occurrence with `replace_all: true` (default `false`; `Str.replace_each`). Without the flag, a rename would need one edit per place, each with unique surrounding lines, or a `write_file` whose preview hides the change. Errors for the model, all before asking:
  - not found: "old_text was not found. Copy it exactly from read_file, including indentation."
  - found several times: "old_text was found 5 times. Add surrounding lines to pick one, or set replace_all to replace all 5."
  - empty `old_text`: "old_text is empty. Use write_file to create a file."
  - `old_text` == `new_text`: "old_text and new_text are the same; nothing to change."

  The preview starts with the line of the first match, clickable in VS Code: `› edit src/cli/View.roc:58`; with `replace_all` also the count: `(5 places)`.
- **`run_command`** `{ command }`: started with `Cmd` `spawn!`, stdout and stderr in one pipe (`MergeWithStdout`, keeps the order). A failing command is useful output, not an error.
  - **Live progress:** `child.read!(Duration.seconds(1))` returns output or a timeout, so there is a tick every second (like the loop in `Session.select!`). The status line shows the elapsed time and the latest output line: `running · 47s · Compiling src/main.roc…`. You judge whether it's stuck.
  - **Stopping:** Ctrl+C is the real stop; nido kills the child itself (a spawned child isn't killed automatically). A safety timeout of 10 minutes, for when nobody watches (once `allow` exists): "Stopped after 10 minutes. Don't start servers or watchers; run commands that finish." The model can't set it; maybe a `nido.conf` setting with step 4. Try it and adapt.
  - **Input:** stdin is `Null`, so a command waiting for input (an editor, a y/n question) fails at once instead of hanging.
  - **Result for the model:** the exit code first ("Exit code 1."), then the output. Long output keeps the first ~20 and last ~80 lines with `[… 412 lines cut …]` between: for commands the end matters most (summary, last error).
  - **What you see after it ends:** the last ~5 lines dimmed, plus the exit code if it isn't 0.
  - **Shell:** `Cmd` runs programs without a shell, so nido wraps the command: `bash -c` if bash is on PATH (Git Bash on Windows, `sh -c` elsewhere), else `cmd /c` on Windows. Models write bash best; `cmd` lacks `ls`, `grep`, `cat`. Detected once at start-up in an adapter (e.g. `bash --version`), passed in through the port; not a setting.
  - **The model knows the shell:** one line in the system prompt, e.g. "Commands run in bash on Windows." (an early piece of roadmap item 4).

## Order

1. ~~`write_file` with `y` / `n` only, every call asked, no settings. Includes check-before-ask, the preview and the streaming status line. Try the flow.~~ Done. Tried with a 1.7B model: after "The user denied this." it retried and looked around, as if the tool had failed.
2. ~~`a` (always this session), the denial reason and skipping the rest after a denial.~~ Done. The 1.7B model got the reason but ignored it.
3. ~~`edit_file` and `run_command`, reusing the flow.~~ Done. Differences from the plan: on Windows only Git for Windows' bash at its install paths is used, not `bash` on PATH (which may be WSL's); the preview of a command doesn't show the folder (always the project). Not yet handled: output is kept in memory without a limit (a command printing endlessly runs until Ctrl+C or the timeout).
4. ~~Saved `allow` / `ask` / `deny` per tool with `/setup`.~~ Done, as its own command `/tools` (first `/permissions`; `/tools` is shorter and can later also turn tools on or configure them), each tool in turn; keys `tools.<tool>`, and `statistics` / `thinking` became `display.statistics` / `display.thinking`. Changes apply from the next message and keep the conversation (the system prompt and tool list are rebuilt; the server reads the conversation again once). The timeout stays in the code.
