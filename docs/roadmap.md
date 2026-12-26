# Roadmap

What nido can't do yet, and what it won't. What it does is in
[behavior.md](behavior.md). When something here is being built, its plan lives in
`plans/` until it is done.

## Context management

The first thing missing: a long conversation runs into the model's context size.

- Warn near the limit, then shorten old tool results in the history, later summarize
  older turns. The same for a resumed session that is already near it.
- Show raw tool definitions, token usage and free context in `/context`.
- Count the system prompt and `AGENTS.md`, and fit the instruction cap to the model's
  context size.
- Tune the `read_file` limits after trying them with a small model.

## Multiline input

`Stdin.line!` sends every line as its own message, and Shift+Enter looks like Enter.
Postponed. Options, simplest first:

- a trailing `\` continues the line
- a `"""` line starts and ends a block
- bracketed paste (`ESC[?2004h`, untested on Windows)
- raw mode with a line editor (`Tty.enable_raw_mode!` and `Stdin.bytes!`;
  [roc-ansi](https://github.com/lukewilliamboswell/roc-ansi) is written for Roc 0.1.0)

## Tools

- `copy_path` and `create_directory` (`write_file` already creates parents).
- A symbol outline for large files (ranges and search first).
- `grep`: regex, or `rg` when installed, and context lines.
- `run_command`: a timeout setting, approval rules per command (such as always allowing
  `roc test`), and optional `head_lines` and `tail_lines`.
- `edit_file`: more than one edit per call, if real use shows it is needed.
- Warn when the folder is not a git repository; maybe show `git diff` after a turn that
  changed files.

## Sessions

- Search, delete and rename saved sessions.
- Save only a conversation's new messages, if long histories make saving slow.

## Project instructions

- Configurable files, or a size limit in `nido.conf`.
- Parent folders, a nested `AGENTS.md` per folder, and `CLAUDE.md`.
- A dim start-up line saying `AGENTS.md` was loaded.
- Reading `AGENTS.md` again on `/tools`, if edits mid-session turn out to matter.

## Providers

- More presets: a generic OpenAI one, OpenRouter, vLLM, Ollama, LM Studio. Each is a
  preset and its tests, not a new code path. A session id can go into a header or a body
  field (`Provider.SessionField`); OpenAI's `prompt_cache_key` and OpenRouter's
  `session_id` would use the second.
- Explicit `cache_control` for models that need it.
- One model list across providers, and settings per provider.
- A cap on output tokens, or a budget per turn.
- Hiding a key while it is typed.
- Showing progress when a chat request itself makes llama.cpp load a model. Nothing
  arrives before a slot starts, and an idle timeout fails before the headers; checking
  `/models` before every turn was dropped as too noisy.

## Not planned

- MCP, subagents and skills. Each is a project of its own; the core agent comes first.
- Diagnostics (they need a language server; `run_command` runs the compiler), images and
  web tools.
- Other protocols than Chat Completions, such as Responses or Anthropic's Messages.
- A custom Roc platform, unless basic-cli lacks something concrete, such as sandboxing.
