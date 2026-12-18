# Plan: setting up nido.conf from inside nido

nido asks for its settings instead of you editing `nido.conf` by hand. Not started yet. Do it after [models.md](models.md) (server and models), since the setup asks for the server URL and can reuse that plan's server check.

## How it works

- **First start.** If there is no `nido.conf`, nido starts a short setup instead of writing the default template (today's behaviour). `/setup` runs the same steps again at any time.
- **One question per line,** each with a default you accept with Enter:
  - the server URL, checked right away (with step 2 of models.md the setup can also wait for the server)
  - whether to show the usage line after an answer
  - how to show thinking (see below)
  - which tools need your permission (see below)
- **Saving.** At the end nido writes each answer with `Conf.set`, which keeps comments and other settings.

## Things to keep in mind

### Old config files

Every setting added later gets a default when its key is missing, so a `nido.conf` from an older version still loads. Unknown keys are errors (they catch typos), so an older nido rejects a newer file.

### Collapsed thinking

Append-only output can't fold text up after it has been printed. Options that fit the CLI style:

- `full`: reasoning streams dimmed, as now.
- `collapsed`: one dim line like `thinking… 340 tokens` that updates in place, the way the status line does. The reasoning is kept, so a command like `/thinking` can print the last one.
- `hidden`: nothing.

### Permissions

Every tool, including the read-only ones, gets `allow`, `ask` or `deny`. A denied tool is left out of the tool definitions. nido knows its tools, so the settings are dotted keys:

```
approval.read_file = allow
approval.list_dir = allow
approval.write_file = ask
approval.edit_file = ask
approval.run_command = ask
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
