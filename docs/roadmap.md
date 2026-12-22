# Roadmap

What's planned and open. Update this file when a plan changes or a question gets answered.

1. **More tools:** `write_file`, `edit_file` and `run_command` are done; the next round (read pages, search, file operations) is planned in `plans/tools.md`.
2. **Approval:** done (y/n/a, the denial reason, skipping after a denial, `/tools` with `allow` / `ask` / `deny` per tool). Open: refusing edits of files the model hasn't read; a memory limit for command output (both in `plans/tools.md`).
3. **Search:** `grep` and `find_path`, planned in `plans/tools.md`, so the model finds code without walking folders.
4. **Project instructions:** `AGENTS.md` from the working directory in the system prompt, plus OS, shell and project folder.
5. **Context management:** warn near the model's context size, then shorten old tool results in the history, later summarize older turns.
6. **Files in parts:** `start_line` / `end_line` for `read_file`, planned in `plans/tools.md`, so large files can be read past `max_lines`.
7. **Safety for edits:** warn when the folder isn't a git repository; maybe show `git diff` after a turn that changed files.
8. **Step limit:** raise `Agent.max_steps` (8) once edit and test loops exist.
9. **Sessions:** save each conversation to disk as it goes (one JSON line per message), list and resume earlier ones, search them. Open: where they live (in the project, gitignored, or per user), and how a resumed session fits the model's context (see 5).

## Open questions

- **Model loading.** Loading looks like `◌ waiting…`: nothing arrives before a slot starts. A live elapsed time needs a timer, which basic-cli can't give while a call blocks; an idle timeout as a tick fails before the headers (see Idle timeouts in [roc-0.1.md](roc-0.1.md)). A `/models` check before every turn was dropped as too noisy. Answered for loads nido starts or waits for (start-up, `/model`): it checks `/models` every second, which gives a live counter. Still open for the autoload a chat request triggers.
- **Multiline input (postponed).** `Stdin.line!` sends every line as its own message, and Shift+Enter looks like Enter. Options, simplest first: a trailing `\` continues the line; a `"""` line starts and ends a block; bracketed paste (`ESC[?2004h`, untested on Windows); raw mode with our own line editor.
