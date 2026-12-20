# Architecture

The shape of nido: one direction of dependency, one word per idea, one voice
for every string. Read this before adding a module, a type or a message.

## The shape

```
                main.roc — the composition root
               plugs adapters into ports, starts the repl
       ┌───────────┬───────────────┬───────────────┐
       │           │               │               │
     cli/      config/         adapters/           │
   terminal    nido.conf       HttpTransport       │
    and text     as text       Files · Shell       │
       │           │           Clock · ConfigFile  │
       │           ▼               │               │
       └──────►  agent/  ──────►  llm/  ◄──────────┘
               loop · tools       chat · models
               sessions · server  SSE · transport

  pure: no pf.*, no I/O except through ports
  a port is declared by the inner module that owns the effect;
  an adapter implements it; main.roc is the only wiring
```

- **`llm/`** speaks the OpenAI-compatible wire: requests, SSE, replies, models.
- **`agent/`** is the loop and its tools: `Agent` decides, `Tools` checks and
  runs, `Session` holds a conversation, `Server` connects and loads.
- **`config/`** is `nido.conf` as text and as types, including the `Save`
  port it exists to fill.
- **`cli/`** drives the core and prints it; `View`, `ChatView` and `ToolView`
  are the only modules that turn state and errors into user text.
- **`adapters/`** are the only modules that touch the world; each exports its
  finished port, built with basic-cli.
- **`main.roc`** sees every module and wires them; nothing else sees `adapters/`.

Dependencies point inward: `cli/ → agent/ → llm/`, `config/ → agent/` (for
`Tools`), `adapters/ →` the port types they implement. `agent/` never imports
`config/` or `cli/`.

## The words

One word per idea, in code, comments and docs.

| Word | Means | Lives in |
|---|---|---|
| `Conversation` | the history, "always" tools, start time, permissions | `Session` |
| `Turn` | one prompt through to its final answer | `Agent` |
| `Step` | one model call inside a turn; never "round" | `Agent` |
| `Call` | one tool call the model asked for | `llm/Chat` |
| `Action` | a checked call, ready to run or approve | `Tools` |
| `Outcome` | what an adapter returns for a tool | `tools/*` |
| `result` / `note` | text for the model / one-line word for the user | `tools/*` |
| `Event` | something shown while it happens | `Session`, `Server`, `Tools`, `llm/Chat` |
| `Port` | a record of effects declared inside | owning module |
| Adapter | the implementation of a port | `adapters/` |
| `View` | text for the human | `cli/View`, `cli/ChatView`, `cli/ToolView` |

Naming:

- nouns for data, verbs for functions, `!` on every effect
- past tense for finished events (`Started`, `Finished`, `Loaded`)
- `-ing` for ongoing ones (`Loading`, `Running`)
- errors are named for what failed (`BadConfig`, `LoadFailed`, `Unreadable`)
- `Try(a, [Reason])` when absence has a reason (`Try(Str, [Unset])`)
- a `Bool` for a yes or no, a tag when there is a third or named case
- units in field names: `_ms`, `_lines`

## The voice

Every string nido prints follows one voice; `docs/behavior.md` holds each
one verbatim.

- **Status** while something happens: a lowercase fragment, no period,
  `…` while it is still going on, ` · ` between parts:
  `waiting…`, `loading qwen… 12s`, `allow?`.
- **Outcomes and errors**: a sentence, capital letter, period, saying what
  happened or what to do next: `Connected to http://…`, `Start llama-server,
  or change url in nido.conf.`
- **Tools** speak in verbs: read, list, write, edit, run.
- Never an exclamation mark, never an apology, never personality for its own
  sake.

## A module's shape

1. imports
2. `##` one sentence: what the module is for, and implicitly what it is not
3. the export block `Name :: [].{` in reading order — data first, then the
   operations in the order a caller meets them, each with its `##` contract
4. private helpers in order of first use
5. `# Tests` in the order of the definitions they test; fixtures get names
   so every line stays within 100 columns

Comments: `##` for the contract, `#` only for a surprise or an invariant a
reader could not guess. Never a `#` that narrates the next line.
