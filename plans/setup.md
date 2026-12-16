# Plan: setting up nido.json from inside nido

nido writes its own config instead of you copying `nido.example.json`. Not started yet. Do it after [models.md](models.md) (server and models), since the setup asks for the server URL and can reuse that plan's server check.

## How it works

- **First start.** If there is no `nido.json`, nido starts a short setup instead of failing with "Could not read nido.json". `/setup` runs the same steps again at any time.
- **One question per line,** each with a default you accept with Enter:
  - the server URL, checked right away (with step 2 of models.md the setup can also wait for the server)
  - whether to show the usage line after an answer
  - how to show thinking (see below)
  - which tools need your permission (see below)
- **Saving.** At the end nido writes `nido.json` with basic-cli's `Path.write_utf8!`. `nido.example.json` can then go.

## Things to keep in mind

### Old config files

Make the settings a nominal record with a default for each field (Roc's `??`, plus `is_eq : _` and `parser_for : _`), the same pattern as `PathArg.Args`. Then a `nido.json` from an older version still loads, and settings added later get their defaults. Remember roc#13616: a `??` default fails on `null`, so nido should never write `null`.

### Collapsed thinking

Append-only output can't fold text up after it has been printed. Options that fit the CLI style:

- `full`: reasoning streams dimmed, as now.
- `collapsed`: one dim line like `thinking… 340 tokens` that updates in place, the way the status line does. The reasoning is kept, so a command like `/thinking` can print the last one.
- `hidden`: nothing.

### Permissions

Every tool, including the read-only ones, gets `allow`, `ask` or `deny`. A denied tool is left out of the tool definitions. nido knows its tools, so the setting can be a plain record:

```json
"approval": { "read_file": "allow", "list_dir": "allow", "write_file": "ask", "edit_file": "ask", "run_command": "ask" }
```

Defaults: `allow` for `read_file` and `list_dir`, `ask` for the rest. The approval flow itself (`y` allows, `n` denies with a reason, `a` always for this session) is in [tools.md](tools.md).

### Where things live

- Reading and writing the file stays in `adapters/Config.roc`, which gains a `save!`.
- The setup questions are terminal work, so they live in `cli/`, with all text in `View`.
- The settings reach the core through `Session.Deps`: display preferences for View, approval for the agent.

## Order

1. Finish models.md (server and models).
2. `/setup` with the URL, the usage line and the thinking display.
3. The `approval` settings, after the flow in tools.md works.
