# Plan: server and model handling

A better first start when the server is down or no model is loaded, a preferred model that nido remembers, and switching models inside nido. Not started yet.

## Now

**No server.** With `model_url` pointing at a closed port, nido clears the screen, shows nothing for about 2.1 s, then prints this and exits:

```
Could not reach http://127.0.0.1:9939/v1/models: client error (Connect)
```

The 2 s come from Windows, not nido (it retries a refused connection on localhost); `curl` to a closed port takes just as long. The problems are the blank screen while waiting and the terse error.

**No model loaded.** nido prints "No model is loaded. Load one on the server, then start nido again." and exits. It also refuses to start while a model is `loading`. With several loaded, it takes the first.

## Server facts (checked on b12022, router mode)

- `POST /models/load` returns at once with `{"success":true}`. The status then goes `loading` → `loaded` in `/v1/models`, so nido has to check until it changes. An already loaded model gives 400 (`model is already running`), an unknown id 404.
- Loading a model leaves the others loaded. `GET /props` shows `max_instances` (4 here) and `models_autoload: true`. We assume the router evicts on its own when full, so **nido never unloads**.
- With autoload, a chat request naming an unloaded model loads it silently (shown as `waiting…`). nido still loads explicitly, to show a live counter and to report a failure at once.
- `POST /models/unload` exists and returns at once (400 `model is not running` if not loaded). nido doesn't need it.

## Decisions

- **Preferred model.** `model = <id>` in the config. nido writes it whenever the user picks a model, but only after the load succeeded.
- **Start.** If the preferred model exists on the server, use it: right away if it is `loaded`, after waiting if it is `loading`, after a load if it is `unloaded`. Otherwise (first run, or the model is gone) show the picker. Other loaded models don't matter.
- **One command, `/model`**, replaces `/models`. It lists the models and asks for a number.
- **Picker.** The same picker at start and in `/model`. Server order, numbers only, a dim `loaded` after models in memory, `•` before the current one (only inside nido):

  ```
    1  lfm3-1.7b  loaded
  • 2  qwen3-8b   loaded
    3  minicpm5-2b
  › 3
  loading minicpm5-2b… 12s
  Switched to minicpm5-2b. The conversation continues.
  ```

  An empty line or anything that is not a listed number asks again at start; in `/model`, an empty line cancels.
- **Load fails** (status falls back to `unloaded`, or the server errors): print the error. At start, show the picker again. In `/model`, keep the current model.
- **History after a switch** is kept (the server's prompt cache is lost). A dim line says so.
- **Ctrl+C**: at the start picker, while waiting for the server, or during a load at start → quit. In `/model`'s picker → cancel. During a load from `/model` → stop waiting and keep the old model. The server keeps loading in the background either way.
- **Server down mid-session**: no change. The error is printed, the history kept, and the user tries again.

## Steps

### 0. Config file `nido.conf` (done)

Replace `nido.json` with a line format of our own, no behaviour change:

```
# llama.cpp server
url = http://127.0.0.1:9931/v1
model = qwen3-8b
```

- Blank lines, `#` comments, `key = value`. Keys and values are trimmed, values are raw text (no quotes).
- Strict: any other line, or an unknown key, is an error with its line number. Later nested settings use dotted keys (`approval.read_file = allow`).
- Parsing and `set(text, key, value)` are pure, in a new module, with tests. `set` replaces the key's line or appends one, so comments and order survive.
- Missing `nido.conf`: nido creates it from a built-in template (`assets/default.conf`, `url = http://127.0.0.1:9931/v1`) and continues. The template is embedded with `import "…" as text`, so `nido.example.conf` isn't needed; `nido.json` and `nido.example.json` go away. `.gitignore`: `nido.conf`.
- `Config.roc` (adapter) reads and writes the file; the parser stays out of the adapter.

### 1. Show something right away (done)

Print the title before connecting, with a dim status line that is then replaced by the model name (the same trick as `waiting…` during an answer):

```
nido · connecting to 127.0.0.1:9931…
```

### 2. A friendly message when the server is down, and wait instead of exiting (done)

```
nido
No llama.cpp server at http://127.0.0.1:9931/v1
Start llama-server, or change url in nido.conf.
waiting for the server… 14s (Ctrl+C to quit)
```

nido checks `/models` with a 1 s pause between checks and continues once the server answers, on a cleared screen. The counter updates on each check; on Windows that is about every 3 s, since a refused connection takes 2 s. `send!` returns `Unreachable` for basic-cli's `NetworkError` and `Other` (a refused connection is `Other("client error (Connect)")`); other errors, like a bad url, still end nido at once. `Session.Ports` gained `ms!` and `sleep!` (both in `Clock.roc`).

### 3. Preferred model and picker at start

The start rule and picker from Decisions, including waiting for a `loading` model. Load: `POST /models/load`, then check `/models` every second until `loaded` (or failed), with `loading <name>… 12s`.

### 4. `/model` inside nido

The same picker and load code. `Deps.model` becomes Repl state that `/model` replaces. `/help` and View drop `/models`.

Do 0, then 1 and 2 (small, and they fix the bad first impression), then 3 and 4 together, since they share the picker and load-and-wait code.

## What it touches

- **New port to save the preferred model** (`save_model!`, adapter in `Config.roc`), called by Session after a successful load.
- **`llm/Models.roc`.** A request for `/models/load`, which sits at the server root, so `/v1` is stripped from the url by a pure function. Deciding the start (use / wait / load / pick) and reading a load's status stay pure.
- **Model as Repl state.** `Deps.model` is fixed at connect today.
- **AGENTS.md**: config section, commands, Status, the "Model loading" open question.
