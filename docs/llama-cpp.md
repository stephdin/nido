# llama.cpp server

The server API nido depends on.

- Router mode: the model is picked per request. `GET /v1/models` lists models with `status.value` (`loaded`, `unloaded`, `loading`) and `aliases` (may be empty).
- `POST /models/load` (server root, not `/v1`) with `{"model": "<id>"}` returns at once with `{"success":true}`; the status then goes `loading` → `loaded`. Already loaded: 400 `model is already running`; unknown id: 404. `POST /models/unload` works the same way (400 `model is not running`).
- Loading a model leaves the others loaded. `GET /props` (root) has `max_instances` (4 by default) and `models_autoload: true`: a chat request naming an unloaded model loads it first, silently.
- Streaming (`"stream": true`): `data: {json}` lines, a blank line after each, then `data: [DONE]`. Each chunk has `choices[0].delta`; the first delta is `{"role":"assistant","content":null}`, then `reasoning_content` or `content` pieces; the last has `finish_reason` and an empty delta.
- A reply with tool calls has `"content": ""` and `finish_reason: "tool_calls"`. Each call: `{ "id", "type": "function", "function": { "name", "arguments": "<JSON string>" } }`.
- `"return_progress": true` adds `prompt_progress: { total, cache, processed, time_ms }` to chunks with an empty delta while the prompt is read: one at 0% when a slot starts, then one per batch (seconds apart on slow machines). `processed` runs from `cache` to `total`. The headers come with that first chunk, so before it the server is silent (connecting, queued, loading a model).
- The last chunk has `timings`: `cache_n`, `prompt_n` (read, without the cache), `prompt_ms`, `predicted_n`, `predicted_ms` (and `*_per_second`). The context in use after a request is `cache_n + prompt_n + predicted_n`.
- A loaded model's entry in `/v1/models` has `meta.n_ctx`, the context of one slot (the most one request can use); `context_length` is the training context. Unloaded models have no `meta`.
- Without other output the server sends a `:` comment every 30 s (`--sse-ping-interval`); `Sse` skips it.
- No API key is needed.
- Use `127.0.0.1`, not `localhost`: llama.cpp listens on IPv4 only, and on Windows basic-cli tries `::1` first, which costs about 340 ms per request.
