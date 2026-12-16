# Plan: server and model handling

A better first start when the server is down or no model is loaded, and switching models inside nido. Not started yet.

## Now

**No server.** With `model_url` pointing at a closed port, nido clears the screen, shows nothing for about 2.1 s, then prints this and exits:

```
Could not reach http://127.0.0.1:9939/v1/models: client error (Connect)
```

The 2 s come from Windows, not nido (it retries a refused connection on localhost); `curl` to a closed port takes just as long. The problems are the blank screen while waiting and the terse error.

**No model loaded.** nido prints "No model is loaded. Load one on the server, then start nido again." and exits. It also refuses to start while a model is `loading`.

## Steps

### 1. Show something right away

Print the title before connecting, with a dim status line that is then replaced by the model name (the same trick as `waiting…` during an answer):

```
nido · connecting to 127.0.0.1:9931…
```

### 2. A friendly message when the server is down, and wait instead of exiting

```
nido
No llama.cpp server at http://127.0.0.1:9931/v1
Start llama-server, or change model_url in nido.json.
waiting for the server… (Ctrl+C to quit)
```

basic-cli has `Sleep`, so nido can check `/models` every few seconds and continue once the server answers. For a nicer message the transport error should become a tag like `Unreachable(url)` instead of a preformatted string, so that View can style it.

### 3. No model loaded: pick one instead of exiting

```
No model is loaded. Pick one:
  1  lfm3-1.7b
  2  qwen3-8b
› 1
loading lfm3-1.7b… 12s
```

### 4. Switch models inside nido

`/model 2` or `/model qwen3-8b`, with `/models` showing numbers.

- `POST /models/load` (already in AGENTS.md), then check `/models` every second until the model's status is `loaded`.
- That checking loop gives a tick, so a live `loading… 12s` becomes possible. This partly answers the "Model loading" open question in AGENTS.md, at least for loads nido starts itself.
- A picker with arrow keys would need raw mode and roc-ansi's key parsing. Numbers work with plain line input, so start with those.

Do steps 1 and 2 first: they are small and fix the bad first impression. Then do 3 and 4 together, since the picker and `/model` share the load-and-wait code.

## What it touches

- **Model as Repl state.** `Deps.model` is fixed at connect today. It becomes state in the Repl that `/model` replaces.
- **New port `sleep!`** in `Session.Ports`, with a small adapter around basic-cli's `Sleep`.
- **`llm/Models.roc`.** A request for `/models/load`, which sits at the server root, so `/v1` is stripped from `model_url` by a pure function. The status check stays pure.
- **History after a switch.** Keep the conversation: the new model can continue it, but the server's prompt cache is lost.

## Check against the server first

- Does `POST /models/load` wait until the model is loaded, or return right away? Checking `/models` works either way.
- What happens to the model that was loaded before? It may stay loaded (RAM), or the router may unload it on its own. It might need `POST /models/unload`.
- Does the router load a model automatically when a request names an unloaded one? If so, a switch could simply be picking another model id.
