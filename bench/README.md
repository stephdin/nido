# nido benchmark

End-to-end tests for nido against a live llama.cpp model. Each task starts
nido in a small temporary project, sends one prompt, answers approval prompts,
and checks both what happened through the harness (tool calls and approvals)
and the resulting files or answer.

The benchmark is written in Roc (`bench/main.roc`) using basic-cli's `Cmd` and
`Path`. The task definitions, parsing, checks, options and model lookup are
pure modules with `expect`s, run by `task test`. The runner spawns nido with
piped stdin/stdout and waits for its exact colored input prompts.

A failure is reported as a failure; the suite is also useful with tiny
models where some tasks may fail.

## Requirements

- a built nido binary: `task build`
- a running llama.cpp server with a loaded model (default
  `http://127.0.0.1:9931/v1`; the model is detected from `/models`)
- Roc 0.1.0 (already needed by nido)

## Run

```sh
task bench
task bench -- --only read_file,edit_file --verbose --keep
roc bench/main.roc --list
```

Useful flags:

- `--list` — list tasks and exit
- `--only a,b` — run selected tasks
- `--model ID` — use a model; default is the first model listed as `loaded`
- `--url URL` — server base URL (default `http://127.0.0.1:9931/v1`)
- `--timeout SECONDS` — per-turn limit (default 240)
- `--startup-timeout SECONDS` — start-up limit (default 60)
- `--approval y|a|n` — what to type at `allow?` prompts (default `y`)
- `--binary PATH` — nido binary (default `dist/nido` or `dist/nido.exe`)
- `--verbose` — print the cleaned transcript for every task
- `--keep` — keep the temporary task workspaces

## Tasks

Each task gets a fresh `nido.conf` with read-only tools allowed and changing
tools set to `ask`, `display.thinking = collapsed`, and its own fixture files.

| Task           | What it checks                                                                 |
| -------------- | ------------------------------------------------------------------------------ |
| `chat`         | plain one-word answer without tool use                                         |
| `read_file`    | reads `src/secret.txt` and answers with the value inside                       |
| `list_dir`     | lists `src`, including a subfolder                                             |
| `grep`         | finds literal `needle` in two files                                            |
| `find_path`    | finds all `.txt` files with `**/*.txt`                                         |
| `write_file`   | approval preview, creates a new file and folder                                |
| `edit_file`    | reads first, then edits `src/greet.txt` with approval                          |
| `run_command`  | runs `python sum.py` with approval and answers `42`                            |
| `delete_path`  | deletes `src/junk.txt` and leaves `src/keep.txt`                               |
| `move_path`    | moves `src/old.txt` to `src/moved.txt`                                         |
| `fix_and_test` | multi-step: reads `calc.py`, edits the bug, runs `check.py` and replies `PASS` |

The harness looks for nido's exact ANSI-colored prompts (`› `, `◌ allow? `,
`◌ why deny? `), not just their text, so model output cannot be confused with
a prompt. File checks run against the fixture workspace before it is deleted.

## Modules

- `bench/main.roc` — the app: options, model lookup, the task loop, output
- `bench/Runner.roc` — temporary project, `Cmd` pipes, marker loop, file states
- `bench/Parse.roc` — marker search, terminal cleanup, tool lines, answer, usage
- `bench/Check.roc` — evaluates each task's checks and formats errors
- `bench/Report.roc` — what is printed about each task and the whole suite
- `bench/Tasks.roc` — the 11 tasks, fixtures, prompts and checks
- `bench/Args.roc` — command-line parsing
- `bench/Models.roc` — finds the loaded model on the server

## The transcript

`task transcript` guards what nido prints. It compiles a dev build
(`dist/nido-dev`), types a fixed script into it (every slash command, a few
messages, a server that fails) and compares the output, colors included, with
`bench/transcript/expected.txt`. It takes about fifteen seconds and needs no
model: a small fake llama.cpp server on a free port answers.

When a string changes on purpose, record it again with
`task transcript -- --record` and read the diff.

The folder, port, start time and seconds are replaced by placeholders, control
codes are shown as `␛`, `␍` and `␇`. The operating system and shell in the system
prompt are not replaced: the recording is from Windows with Git Bash.

Not covered:

- Ctrl+C, which can't be piped; try it by hand with the binary
- a successful `/provider` switch or `/resume` across providers, which go to a
  preset's built-in URL
- tool calls and approvals, which the benchmark above covers

The parts, in `bench/transcript/`: `Scenes.roc` (what is typed),
`FakeServer.roc`, `Recording.roc` (placeholders and comparing) and `main.roc`.
