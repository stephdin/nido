# Providers: llama.cpp and OpenCode Zen/Go

## Goal

- Keep llama.cpp as the default provider, with model loading and its extras
  (status, progress, timings, context size). It can point at a local or a
  remote server; the URL decides.
- Add OpenCode Zen and OpenCode Go, including their stable per-conversation
  session key.
- Store credentials in a project-root `.env` (and read the process environment),
  never in `nido.conf` or transcripts.
- Keep the core pure and make another OpenAI-compatible provider a preset plus
  tests, not a new code path.
- Keep prompt prefixes cache-friendly and surface cache/cost data when a
  provider reports it.
- Treat provider and model as part of the conversation: a conversation never
  moves to another provider or model silently, and every provider change shows
  its destination.
- Allow switching provider/model at runtime, per conversation and
  mid-conversation, without provider-specific code (slice 5).

## Scope

- **First pass (slices 1–4):** one active provider at a time; llama.cpp,
  OpenCode Zen and OpenCode Go; `.env`; tolerant parsing; cache/cost fields
  parsed; `/setup` chooses the provider.
- **Slice 5:** runtime provider switching with `/provider` and the existing
  `/model` picker; the conversation, session id and provider/model stay
  together. `/provider` lists the three presets and then reuses the model
  picker. Mid-conversation is `/provider` without `/new`.
- **Deferred:** generic `openai` preset, OpenRouter preset, explicit
  `cache_control`, combined cross-provider model list, per-provider config
  sections, output-token caps and budgets, masked key input, context
  management.
- If this file gets unwieldy, the runtime switching section can move to
  `plans/provider-switching.md` without changing the design.

## Words

One word per idea:

| Word       | Means                                                                 |
| ---------- | --------------------------------------------------------------------- |
| `Provider` | a named server profile: URLs, auth, capabilities, session field       |
| `Endpoint` | where a session talks: URL, provider, transport client                |
| `Env`      | the name/value map loaded from the process and `.env`                 |
| session id | nido's stable id for one conversation, sent as the provider's session field |

"Engine" from the old docs becomes "provider" where it meant a named profile.
Keep "capabilities" for the wire flags inside a provider.

## Design principles

- **Parse tolerantly, send by capability.** Responses may contain any subset of
  llama.cpp's fields, OpenAI's `usage`, either reasoning field name, or a status
  object; decoding accepts them all without asking the provider. Only things
  that change what nido sends (`return_progress`, `stream_options`) or does
  (load/poll, retry waiting, session field) are gated by the provider profile.
- **Profiles are data.** `llm/Provider.roc` holds presets and pure helpers.
  `Chat`, `Models`, `Server` and `Session` read fields of the profile; no
  `if provider == Opencode` branches outside `Provider.roc`.
- **One wire.** Everything here speaks OpenAI Chat Completions. A non-compatible
  protocol (Anthropic Messages, Responses) is out of scope and would be its own
  `llm/` module, not a provider preset. OpenCode translates paid text models to
  Chat Completions, including those whose native API is Responses.
- **Ports stay effects only.** Env reading/writing, static auth headers, random
  session ids and transport live in ports/adapters. Parsing, URL mapping, header
  selection and capability decisions are pure and tested.
- **No provider-specific duplication.** OpenCode Zen and Go share one capability
  set; only URLs and defaults differ. llama.cpp is the only preset with
  `loads: True`.
- **Conversations never move silently.** Provider and model belong to the
  conversation. Changing them is explicit (`/provider`, `/model`, `/setup`),
  visible, and names the destination host; resuming restores the stored pair
  and never falls back to another endpoint.

## The providers

| Config word    | Label         | Default URL                                      | Key env            | Auth     | Loads | Progress | Stream usage | Session key                 | Waits |
| -------------- | ------------- | ------------------------------------------------ | ------------------ | -------- | ----- | -------- | ------------ | --------------------------- | ----- |
| `llama.cpp`    | llama.cpp     | `http://127.0.0.1:9931/v1`                       | none (overridable) | optional | yes   | yes      | no           | none                        | yes   |
| `opencode-zen` | OpenCode Zen  | `https://opencode.ai/inference/openai/v1`        | `OPENCODE_API_KEY` | required | no    | no       | verify       | header `x-opencode-session` | no    |
| `opencode-go`  | OpenCode Go   | `https://opencode.ai/inference/go/openai/v1`     | `OPENCODE_API_KEY` | required | no    | no       | verify       | header `x-opencode-session` | no    |

- `llama.cpp` is one preset for local or remote servers; `/setup` decides the
  URL. There is no separate remote-llama.cpp provider.
- There is no generic `openai` preset in this pass. Adding one later is still a
  preset plus tests, not a new wire path.
- "Key env" is the default variable name; `api_key_env` in `nido.conf` overrides
  it for any provider (including llama.cpp started with `--api-key`).
- `waits` means `Server.connect!` polls an unreachable server at start-up only.
  Waiting makes sense for a local server the user starts separately; a hosted
  URL is usually a bad URL/key and should fail at once. `/provider` and `/resume`
  report errors immediately without waiting.
- `stream_usage` for OpenCode is marked "verify": check a live streaming
  response for `usage` and whether `stream_options` is accepted; otherwise leave
  it off and read usage only when the server sends it anyway. Parsing does not
  depend on this flag.
- `url` stays required in `nido.conf`; every current preset has a default URL.
  Setup asks for a URL only for `llama.cpp` (prefilled with the current or
  default one); OpenCode presets and `/provider` use their built-in URL without
  asking. A custom OpenCode proxy URL is edited in `nido.conf`.
- The session key placement is data (`Header(name)`, `Body(name)` or `None`),
  not provider-specific request code. `llama.cpp` sends none; OpenCode uses
  `Header("x-opencode-session")`. A future OpenAI/OpenRouter preset can add
  `Body("prompt_cache_key")` or `Body("session_id")` when verified (see Caching
  and costs).
- OpenCode Zen and Go are two separate lanes (separate base URLs and model
  lists) that share `OPENCODE_API_KEY`; they stay two presets.

## Provider profile

```roc
Provider : {
	name : Str,                  # the config word
	label : Str,                 # for messages: llama.cpp, OpenCode Zen, OpenCode Go
	default_url : Str,           # every current preset has one
	kind : [LlamaCpp, OpenCode],
	auth : Auth,
	key_env : Try(Str, [None]),  # default env var; api_key_env overrides
	capabilities : Capabilities,
	loads : Bool,
	waits : Bool,
	session : SessionField,
}

Auth : {
	mode : [None, Optional, Required],
	header : Str,                # "Authorization"
	prefix : Str,                # "Bearer "
}

Capabilities : {
	progress : Bool,             # send "return_progress": true
	stream_usage : Bool,         # send stream_options.include_usage
}

## Where the conversation id goes: OpenCode's header, an OpenAI/OpenRouter body
## field, or nowhere.
SessionField : [None, Header(Str), Body(Str)]
```

`Provider` exports the presets, `from_word` for `Config`, and pure helpers:
`models_url`, `auth_headers`, a destination helper (label plus host for change
notices), and label/hint strings for views. URL layout is a `kind` lookup, not a
field holding a function, so profile values compare and print cleanly.

### URLs

Chat is always `${url}/chat/completions`. Models are usually `${url}/models`.
OpenCode's documented `/inference/openai/v1` chat root differs from its
`/inference/v1/models` list root:

- `opencode-zen`, `url = https://opencode.ai/inference/openai/v1` →
  models `https://opencode.ai/inference/v1/models`
  (replace the `/openai/v1` suffix with `/v1`).
- `opencode-go`, `url = https://opencode.ai/inference/go/openai/v1` →
  models `https://opencode.ai/inference/go/v1/models`.
- Legacy aliases `https://opencode.ai/zen/v1` and
  `https://opencode.ai/zen/go/v1` use `${url}/models`.
- Any other URL with an OpenCode preset falls back to `${url}/models`; a future
  `models_url` config override can cover proxies.

All four forms get `expect` tests. Verify against the live endpoints during
implementation.

## Transport and endpoint

`llm/Transport.roc` and `adapters/HttpTransport.roc`:

- `Transport.Request` gains `headers : List((Str, Str))` for per-request headers
  (providers whose session key is a `Header`). Tests can assert them.
- `Transport.Client` owns the static headers (auth) in its closures and adds
  them to every request; `HttpTransport.client` takes `{ base_url, headers }` or
  `{ base_url, auth }`. Secrets stay out of pure request values, error messages
  and transcripts.
- `Llm.Endpoint` bundles the rest:

```roc
Endpoint : {
	url : Str,
	provider : Provider,
	client : Transport.Client,
}
```

`Llm.stream!/list_models!/load_model!` take an `Endpoint`. `base_url` moves from
`Transport.Client` to `Endpoint` so there is one source for `Unreachable(url)`
and `View.connecting`. `Session.Ports` replaces `client` with `endpoint`;
`Setup` rebuilds it through a pure header helper when provider, URL or key
changes. (Alternative if the diff gets noisy: keep `ports.client` and add
`ports.provider`; the design is the same.)

## Requests, streams and models

- **Chat request** (`Chat.request`): takes the provider/capabilities.
  - Always: `messages`, `model`, `stream: true`, `tools` when non-empty.
  - `return_progress: true` only when `capabilities.progress`.
  - `stream_options: {include_usage: true}` only when
    `capabilities.stream_usage`.
  - the provider's session field when the conversation has an id (see below):
    `Header(name)` adds a request header, `Body(name)` adds a top-level JSON
    field, `None` sends nothing.
  - The `llama.cpp` preset must produce the exact current serialized body (a
    golden test); test constructors may change, the body may not.
- **Chat stream** (`Chat.parse_event`): accepts all shapes.
  - Reasoning from `reasoning_content` or `reasoning`; if both appear, prefer
    `reasoning_content`.
  - llama.cpp `timings`, `prompt_progress` and `error` unchanged.
  - OpenAI `usage` fills the step's token counts when `timings` is absent:
    `prompt_tokens`, `completion_tokens`,
    `prompt_tokens_details.cached_tokens`, `cache_write_tokens`; optional
    `cache_discount`/`cost`/`list_cost` are parsed when present. OpenRouter-style
    final chunks with a non-empty `choices` array work because parsing tolerates
    them; `Llm.stream!` must keep the final event carrying usage.
  - Normalize token meaning: llama.cpp's `prompt_n` excludes cache, while
    OpenAI's `prompt_tokens` includes cached tokens. Store `cached` separately
    and `prompt` as uncached tokens so context is
    `cached + prompt + generated` for both providers.
  - `Timings.prompt_ms` and `Timings.generated_ms` become
    `Try(F64, [Unknown])`. `Session.usage` sums tokens, durations (when known)
    and reported costs across the steps of the turn; the footer omits `tok/s`
    when the duration is unknown. Turn time still comes from `Session.Clock`.
    Footer display: `in` = total input with cached in parentheses; cost = the
    turn's reported cost (sum of step costs), shown as `list` when it is the
    list price (Go within allowance); omit cost when none was reported. No
    conversation/session total.
- **Models** (`Models.request`, `Models.parse_response`):
  - Models URL from `Provider.models_url`.
  - `status` is optional; missing becomes a new `Unsupported` status that shows
    no status word (like `Unloaded`), not a hidden row. `Server.select!` only
    loads/polls when `provider.loads`; otherwise it returns `Active`
    immediately.
  - Context size is extracted from `meta.n_ctx`, `context_length`, or OpenCode's
    `limit.context` when present; otherwise `Unknown`.
  - `aliases` stay optional; name is first alias, else id.
  - If an entry advertises chat support (OpenCode's `api` object/capabilities),
    add a general `Model.chat : Bool` (default `True`) and filter the
    start-up/picker list to chat models. Verify the live shape first.
  - `POST /models/load` and status polling remain llama.cpp only.
- **Server/connect**:
  - `provider.waits` decides start-up retry (`llama.cpp` waits; hosted fails
    immediately). `/provider` and `/resume` never wait; they report the error and
    let the user retry or switch.
  - `WaitEvent`/views get the provider label or hint instead of hardcoded
    "llama.cpp"/"llama-server" text.

## OpenCode specifics

- **Zen (Console Models)**: chat root `https://opencode.ai/inference/openai/v1`,
  models `https://opencode.ai/inference/v1/models`, bearer
  `OPENCODE_API_KEY`. Older `https://opencode.ai/zen/v1` remains an alias.
- **Go**: chat root `https://opencode.ai/inference/go/openai/v1`, models
  `https://opencode.ai/inference/go/v1/models`, legacy
  `https://opencode.ai/zen/go/v1`; same `OPENCODE_API_KEY`. Requires the stable
  session key.
- **Session key**: `Provider.session = Header("x-opencode-session")`, so chat
  completion requests carry `x-opencode-session: <id>`. Zen also uses it for
  prompt caching; `/models` does not need it. One stable id per conversation,
  never a new one per request or shared across conversations. Use a `ses_`
  prefix to match documented examples; verify that arbitrary stable strings are
  accepted before relying on the exact format.
- **Free models** return 403 to non-OpenCode clients; nido prints the server's
  `BadStatus` body. No special-casing.
- **Models list**: inspect a live response for `api`, `capabilities`, `limit`
  and `modalities`; capture fixtures before writing parsers. Don't invent field
  names from memory.
- **Two lanes, one key**: Zen and Go are separate OpenAI-compatible base URLs
  and model lists that share `OPENCODE_API_KEY`. There is no native single base
  URL for both; keep them as two presets.
- Paid GPT models may use Responses natively, but Console translates Chat
  Completions for text models; nido keeps using Chat Completions. Verify the
  live models before relying on this.

## Conversation session ids

- Add `session_id : Str` to `Session.Conversation`, created once in
  `new_conversation!` and kept on resume. `/new` gets a new id; `/model`,
  `/tools`, `/provider` and `/setup` keep it.
- Generate it through a new tiny `Session.Random` port
  (`seed_u64! : () => Try(U64, [Failed(Str)])`, adapter wraps basic-cli
  `Random.seed_u64!`) plus a pure formatter (`ses_` + hex). If entropy fails,
  fall back to `ses_` + lowercase hex from the current clock time rather than
  failing conversation start.
- `Session` passes the conversation id with each request; `Chat.request` places
  it per `Provider.session` (`Header(name)` or `Body(name)`). `Session` does not
  know the header/field name; `None` ignores the id.
- `Transcript` persists `session_id` and `provider` so resuming continues the
  same provider conversation/cache and restores provider/model. Update the
  `sessions.db` schema directly to include both columns (no migration; there are
  no users yet; delete any local development database). Resume with an empty
  session id gets a fresh id.

## Conversation provider, model and resume

- A conversation carries its provider and model (the endpoint pair), so it never
  moves to another provider or model by accident.
- `/provider` and `/model` update the current conversation and save the new
  preference in `nido.conf` for future conversations.
- `/setup` is an explicit setting change: the conversation continues on the new
  provider/model, the destination is announced, and the new preferences are
  saved.
- `/resume` restores the stored provider and model for that conversation and
  does not rewrite `nido.conf`; `/new` uses the configured default.
- If the restored provider/model cannot be used (missing key, server down, model
  gone), say so, keep the conversation loaded, and send nothing. No waiting,
  retrying or fallback on resume; the user must switch explicitly with
  `/provider` or `/model`, or fix the key/setup.
- On resume, make one quick model-list request (no waiting, no retries) after
  loading to confirm the provider answers and the model is listed; a missing key
  is caught before that. Report a failure under the resumed line.
- Recent conversations get a dim resumed line naming provider, model and host;
  see Setup and strings.

## Caching and costs

Prompt caching reuses a matching prefix (tool definitions, system prompt, then
history). A provider's cache, its session stickiness and its billing all key on
things nido controls; the plan must keep them stable and show when they work.

### Prefix invariants (nido already mostly has these)

- The system prompt is built once per conversation, with the conversation's
  start time and `AGENTS.md`; resume preserves `started`, `instructions` and
  messages. Do not add per-request values (current time, request ids, changing
  tool order) to the system prompt or tools. `Tools.all` order stays fixed.
- History is append-only: tool calls and results are appended, never edited or
  reordered. Reasoning is not re-sent in Chat Completions history, which keeps
  messages stable.
- `/tools` (permissions change) rebuilds the system prompt, `/new` starts a new
  prompt, and `/model`, `/provider` or `/setup` changing provider/model starts
  a different cache. These are deliberate invalidations; document them rather
  than hiding them. `Session.with_permissions` keeps `started`, and resume keeps
  the session id, so unchanged configurations continue to hit.
- `Chat.message_json` and tool JSON must stay deterministic (same field order
  and serialization) across turns; add a test that the serialized history prefix
  is unchanged when a turn is appended.

### Session keys and sticky routing

- The same conversation id goes into every chat request (see above): OpenCode
  `Header("x-opencode-session")`; OpenRouter (future) supports
  `Body("session_id")` or `Header("x-session-id")`; OpenAI-hosted (future or
  opt-in) supports `Body("prompt_cache_key")`. All are the same `SessionField`
  mechanism.
- Provider notes, verified against current docs:
  - **OpenAI**: automatic prefix caching (minimum cacheable length around 1,024
    tokens on newer models); cached KV lives on individual machines, so a stable
    `prompt_cache_key` helps routing stickiness. Usage reports
    `prompt_tokens_details.cached_tokens`; cache writes cost ~1.25× input on
    newer models (12-hour explicit writes up to 2.5×), reads are discounted
    (~0.1×). Cache writes cost more than cached reads; do not churn the prefix.
  - **OpenRouter**: sticky routing is automatic per account/model/conversation
    (hashes the first system + first non-system message by default), or keyed by
    `session_id`/`x-session-id`; expires after ~60 minutes of inactivity. Manual
    `provider.order` overrides automatic stickiness. Router models
    (`openrouter/auto`, Pareto) may change the resolved model between turns,
    changing cache and price. Usage has `cached_tokens`, `cache_write_tokens`,
    `cache_discount`.
  - **OpenCode**: `x-opencode-session` is the stable per-conversation key;
    required on Go and used for prompt caching on Console/Zen.
  - **llama.cpp**: local slot/prefix cache; `timings.cache_n` shows the cached
    prompt tokens. Reloading, switching models or router eviction loses it; no
    billing.
  - **Anthropic-style models**: may need explicit `cache_control` (top-level or
    per content block), which nido's plain-string messages do not send. OpenCode
    may translate it at the gateway via the session key; verify. Explicit
    breakpoints are out of scope for this pass.

### Observability and guardrails

- `stream_options.include_usage` (and parsing `usage` even when not requested)
  is what makes cache/cost visible in a stream. Tokens: llama.cpp `cache_n` and
  OpenAI `cached_tokens`/`cache_write_tokens`; cost: OpenRouter
  `cache_discount`, OpenCode `usage.cost`/`usage.opencode.list_cost`.
- Normalize usage before display: `cached` is separate from uncached `prompt`,
  and total input is `cached + prompt`. The footer shows total input, cached
  tokens in parentheses, and the turn's reported cost when present, so a user
  can confirm the cache is hitting; exact strings go into `docs/behavior.md`.
- Cost display: sum the reported step costs for the turn. If the charged cost is
  non-zero, show it; else if OpenCode Go reports `usage.cost` as zero and
  `usage.opencode.list_cost` is present, show that labelled `list`. Omit cost
  when no step reports it. No conversation/session total in this pass.
- Cost guardrails: keep `Agent.max_steps` (128); consider an optional output
  token cap (`max_completion_tokens`/field names per provider) and per-turn
  token/cost budget later rather than silently adding parameters now. Do not
  retry a completed/failed generation automatically; `Server.connect!` only
  retries the model list, which is safe. Prefer explicit model/provider
  selection for cost-sensitive users; document that auto-routing/fallbacks can
  change price and that OpenCode free models return 403 outside OpenCode.
- Cancellation: Ctrl+C may still bill generated tokens and may lose the final
  usage chunk, so cache discount and usage are missing; OpenRouter notes
  cancelled streams are usually billed at the uncached prompt rate. Keep the
  existing interrupted semantics and do not invent usage for a cut stream.

## Runtime provider switching

Goal: choose provider and model without restarting nido. Provider and model
belong to the conversation; switching keeps the conversation (mid-conversation
allowed) and its session id; `/new` starts a fresh conversation with the
configured default.

### Why it fits the design

- `Session.Active` is `{ ports, model }`; `Conversation` gains `provider` and
  `model` alongside its history, permissions, instructions and session id;
  `Agent` stays provider-agnostic.
- A switch is: build the target `Endpoint` from its `Provider`, URL and env
  headers, run `Server.select!` for the chosen model (loads llama.cpp models,
  immediate for others), replace `$active` in `Repl`, and update the
  conversation's provider/model. History and session id stay.
- `Session.Ports` needs an endpoint builder (`endpoint_for`) and `Repl` owns the
  current active endpoint/model. No new wire code.
- Every provider change is announced with its destination host; no silent move
  or automatic fallback.

### UI and config (recommended minimal path)

- New `/provider` command: lists the three presets (`llama.cpp`, OpenCode Zen,
  OpenCode Go), with no URL question (all have defaults), asks for a required
  key not already in the env (saved to `.env` after the switch succeeds), then
  reuses the model picker/`Server.select!` for that provider. Switching to a
  provider whose key is already in `.env`/environment never asks again (Zen and
  Go share `OPENCODE_API_KEY`). On a provider change, clear `api_key_env` so the
  target uses its default variable; saved `.env` keys stay. Apply and save only
  after a model is chosen; cancel leaves the provider, model, `nido.conf` and
  `.env` unchanged. If the target is unreachable or the model is missing, show
  the error and return to the prompt; `/provider` never waits. Keep `/model`
  within the active provider. No combined cross-provider model list at first: it
  would fetch every provider (some may be offline) and OpenCode's list is large.
- `/provider` writes `provider`, the resolved `url` and the chosen `model` to
  `nido.conf`; `/model` writes `model`; `/setup` writes its settings. Custom
  OpenCode proxy URLs are edited in `nido.conf`; per-provider remembered models
  are deferred. `.env` can hold the OpenCode key; the target endpoint takes only
  its own auth headers.
- `/setup` is an explicit setting change: the current conversation continues on
  the new provider/model and the destination is announced.
- `/new` starts a new conversation with the configured default provider/model;
  the top line shows it.

### Resume, transcript and session identity

- A conversation carries its provider and model. Store both in `sessions.db`
  alongside `session_id` (schema updated directly; no migration) so resume
  restores them and the list is unambiguous.
- `/resume` restores the stored provider/model for that conversation and does
  not rewrite `nido.conf`.
- On resume, after loading, make one quick model-list request (no waiting, no
  retries) to confirm the provider answers and the model is listed; a missing
  key is caught before that. If it fails (missing key, server down, model gone),
  print the error under the resumed line, keep the conversation loaded, and send
  nothing. No fallback; the user must switch explicitly.
- Keep one `session_id` across switches: OpenCode sees one stable conversation,
  llama.cpp ignores it; provider caches are separate, so switching back hits
  only if that provider's cache has not expired.

### Visibility and caveats

- **Every provider change is visible.** The top line/window title names the
  provider and model; a change prints e.g.
  `Switched to OpenCode Zen · <model>. The conversation will now be sent to opencode.ai.`
  or `Switched to llama.cpp · <model>. The conversation will now be sent to <host>.`
- **Remote history:** switching between local llama.cpp and hosted OpenCode sends
  the whole conversation and tool results to the new endpoint. The change
  notice always names the destination; no silent switch.
- **Context size:** a smaller-context target may overflow the history; context
  management is still missing, so show the model's context when known.
- **Cache reset:** the first request on the target model/provider writes its
  cache; prefix changes from `/tools` and a new model apply as usual.
- **llama.cpp loading:** switching to an unloaded model loads and polls; the
  router may evict another model, and nido does not unload.
- **Cross-provider history:** standard Chat Completions tool messages should
  carry over; test a mid-tool-loop switch between llama.cpp and OpenCode.

## Configuration and `.env`

### `nido.conf`

```
provider = llama.cpp
url = http://127.0.0.1:9931/v1
api_key_env =
model =
...
```

- `provider` defaults to `llama.cpp` when missing (`BadValue` lists the words
  when unknown). Values: `llama.cpp`, `opencode-zen`, `opencode-go`. Rewrite
  `Config.template` with comments.
- `api_key_env` is optional; unset means the provider's default env var.
  Changing provider via `/provider` or `/setup` clears it so the target uses its
  default variable; saved `.env` keys remain, so no re-entry is needed when the
  target's default variable is already set.
- The key value is never stored in `nido.conf`.
- `provider`, `url` and `model` describe the active endpoint; `/provider` writes
  all three, `/model` writes `model`, and `/setup` writes its settings.

### `.env`

- Project-root `.env`, gitignored, protected like `nido.conf`/`sessions.db`.
- `config/Env.roc` is pure: parse, lookup, set, and the `Env.Save` port.
  `adapters/EnvFile.roc` reads the process environment and `.env`, implements
  `Env.Save`, and exports the loaded `Env` map. Precedence: process environment
  overrides `.env` (standard dotenv behavior); a missing `.env` is empty; missing
  `.env` + no process var is "not set".
- Grammar (decide in iteration, proposed): blank lines and `#` comments, optional
  `export `, `KEY=VALUE` split at the first `=`, trimmed key/value, matching
  surrounding single/double quotes stripped. No variable expansion. Duplicate
  keys: last wins (shared-file convention; unlike strict `nido.conf`). Malformed
  lines: strict `BadLine(line)` with the existing line-numbered error style;
  `.env` is also nido-managed.
- `Env.set` replaces a key's line or appends one, preserving comments, order and
  line endings, and writes `KEY=value` (quoting when the value needs it).
- Missing required key: startup error naming the variable, e.g.
  `OPENCODE_API_KEY is not set. Add it to .env or the environment.` Never print
  the value.
- `/setup` and `/provider` write a newly entered key to `.env` under the
  effective env var name through `Env.Save`. The key is visible while typing and
  the entered line is erased after Enter; raw-mode masking is deferred. Save it
  only after the whole flow succeeds. `Env` is explicit in `Repl`/`Setup` state:
  after a successful save the updated map is used to build the new endpoint, no
  restart.
- A missing optional key sends no auth header and lets the server answer; a
  missing required key is an error before the request.
- Root `.env` is blocked from `read_file` and writes; `grep`/`find_path` skip
  any `.env`, so the model cannot pull secrets into the transcript. `run_command`
  can still read it if the user approves a command; note this limitation.
- The env map is loaded at start and updated in memory after a key is entered.
  Initially only provider auth uses env values; URLs or other settings are a
  later extension.

## Setup and strings

- First-start/`/setup` flow: provider (list `llama.cpp`, OpenCode Zen, OpenCode
  Go); for `llama.cpp` its server URL (prefilled with the current or default
  URL, checked right away; Ctrl+C there asks again); for OpenCode no URL, built
  in or the current one when the provider is unchanged; API key if required and
  not already in the env; then statistics/thinking as today. A newly entered
  key is visible while typing, its line is erased after Enter, and it is saved
  to `.env` only after the whole flow succeeds; Ctrl+C leaves `nido.conf` and
  `.env` untouched.
- `/provider` reuses the provider question, missing-key prompt and model picker;
  cancel is atomic (nothing saved). A required key already in the env is reused
  silently; switching Zen/Go or back to a configured provider does not prompt
  again.
- The top line and window title include provider and model:
  `nido · OpenCode Zen · <model> — <folder>`.
- After `/resume`, the existing resumed block is followed by a dim line naming
  provider, model and host:
  `Resumed #7 · <title> · 12 messages.`
  `Conversation resumed · OpenCode Zen · <model> · opencode.ai`
  (`llama.cpp` uses the URL host, e.g. `127.0.0.1:9931`).
- Proposed strings (exact wording goes into `docs/behavior.md` with the code):
  - Unknown provider: reuse `BadValue` with the three words.
  - Missing key: `OPENCODE_API_KEY is not set. Add it to .env or the environment.`
  - Provider change: `Switched to <label> · <model>. The conversation will now be sent to <host>.`
  - Unreachable (llama.cpp): existing `No llama.cpp server at <url>` and
    `Start llama-server, or change url in nido.conf.`
  - Unreachable (hosted): `No server at <url>.` plus
    `Check url and api_key in nido.conf and .env.`
  - Load failed stays llama.cpp-specific because only llama.cpp loads.
- `View.error(Unreachable(url))` needs the provider (or the event carries a
  hint) so one string does not claim every provider is llama.cpp.

## Files to change

- New: `src/llm/Provider.roc`, `src/llm/Endpoint.roc` (or an `Endpoint` type in
  `Llm.roc`), `src/config/Env.roc`, `src/adapters/EnvFile.roc`,
  `src/adapters/Random.roc`.
- `src/llm/Transport.roc`, `src/adapters/HttpTransport.roc`: headers, endpoint
  ownership.
- `src/llm/Chat.roc`: capability-gated body, session field placement (header or
  body), tolerant parsing, optional durations, cache/cost usage fields.
- `src/llm/Models.roc`: provider URLs, optional status/context/chat flag,
  `Unsupported` status.
- `src/llm/Llm.roc`: take `Endpoint`, pass session id/session field.
- `src/agent/Server.roc`: lifecycle gating, `waits` policy, labeled events,
  destination hints.
- `src/agent/Session.roc`: `Ports` endpoint/random/env save, provider endpoint
  builder for switching, `Conversation` session id/provider/model, usage with
  optional durations and cached/cost fields.
- `src/agent/Transcript.roc`, `src/adapters/TranscriptStore.roc`: schema adds
  `session_id` and `provider` directly (no migration); restored provider/model
  on resume.
- `src/config/Config.roc`, `src/adapters/ConfigFile.roc`: `provider`,
  `api_key_env`, template comments, provider/url/model saves.
- `src/main.roc`: load config/env, build the endpoint/ports, pass env/env save,
  startup missing-key handling.
- `cli/Setup.roc`, `Start.roc`, `Repl.roc`, `Input.roc`, `Picker.roc`,
  `ChatView.roc`, `Resume.roc`, `View.roc`: provider question, `/provider`
  command, key/env save, labels/hints, provider/model top line, change notices,
  resume line, cached/cost display in the usage footer, help text.
- `src/agent/Tool.roc`, `src/agent/Tools.roc`, `src/agent/tools/ReadFile.roc`,
  `src/agent/tools/Grep.roc`, `src/agent/tools/FindPath.roc`,
  `src/adapters/Files.roc`: protect `.env` from edits and reads and skip it in
  searches/walks.
- `.gitignore`: add `.env`.
- `docs/architecture.md`, `docs/behavior.md`, `docs/features.md`,
  `docs/roc-0.1.md` (verified `Env`/`Random` facts), add `docs/providers.md`
  and keep `docs/llama-cpp.md` for llama.cpp details. Also update `AGENTS.md`
  and `README.md` where they say llama.cpp only.

## Tests

- `Provider`: word parsing, unknown word, three presets, capabilities, auth
  header cases (none/optional/required/missing), all OpenCode URL forms,
  session field placement (`Header`, `Body`, `None`), labels and destination.
- `Env`: parse (comments, `export`, quotes, CRLF, duplicates, bad lines), lookup
  precedence, `set` round-trip and preservation, required-value quoting.
- `Chat`: llama.cpp body byte-identical; capability-gated body adds
  `stream_options` and drops `return_progress` when set; session key in the
  header or body per provider; both reasoning field names; OpenAI `usage` final
  chunk (including an OpenRouter-style chunk with non-empty `choices`);
  cached/write/cost fields; token normalization (`prompt_tokens` includes cache,
  llama.cpp `prompt_n` does not); optional ms in `Timings`; serialized history
  prefix unchanged when a turn is appended.
- `Models`: OpenAI list without status/aliases/context; OpenCode fixture
  (captured live) with `limit`/`api` fields; `Unsupported` shows no status word
  (not a hidden row); context extraction.
- `ChatView`: footer shows total input with cached in parentheses; omits `tok/s`
  when duration is unknown; sums reported step costs for the turn; labels Go's
  list cost `list`; omits cost when unreported.
- `Session`/`Transcript`: usage math with unknown durations and cached/cost
  fields; session id format and fallback; transcript round-trip with
  `session_id`/`provider`; conversation provider/model affinity; resume restores
  stored provider/model and does not rewrite config; unavailable target errors
  without fallback; `/provider` keeps the conversation; `/new` uses the
  configured default; provider-change notice/resume line/top line; required key
  already in env is reused without prompting.
- Effectful checks with throwaway apps (deleted afterwards): `.env` read/write
  and precedence; key entry clears the line; OpenCode live request shows
  `x-opencode-session` stable across turns and resume; auth failure message;
  llama.cpp regression; a mid-conversation switch between llama.cpp and
  OpenCode including a tool call; resuming a session with an unavailable
  provider shows the error and sends nothing; switching back to a provider
  whose key is already in env does not prompt.
- Finish with `task fmt`, `task check`, `task test`.

## Implementation slices

1. `Provider` profile (three presets), `Endpoint`, transport headers, `Config`
   provider/key env, pure `Env` plus adapter reading `.env`/process env. Keep
   llama.cpp behavior identical.
2. Tolerant chat/models decoding, capability-gated requests, optional durations,
   cache/cost usage fields, lifecycle/waits gating; verify against llama.cpp and
   captured fixtures.
3. Conversation session ids (`Random` port, `Conversation.session_id`,
   transcript schema with `session_id` and `provider`, `SessionField` placement
   in header/body) and the OpenCode Zen/Go presets and URL mapping.
4. `.env` writing + `/setup` provider/key flow (key visible, line cleared after
   Enter, saved on success), secret read protection, cached/cost display, View
   hints, provider/model top line, docs and full manual checks.
5. Runtime provider switching: `/provider` (three presets, key prompt, model
   picker, atomic cancel, no waiting), `endpoint_for`, active replacement in
   `Repl`, conversation provider/model, `/new` configured default, `/resume`
   restoring stored provider/model with one quick model-list check, no fallback,
   provider-change notices, resume line; verify mid-conversation switches
   (including a tool call) and resume.

Slice 5 is implemented. `/provider`, `/model` and `/setup` keep the conversation
(and its session id) and persist provider/model; `/resume` switches to the
stored pair after one model-list check; `/new` returns to the configured
default without waiting or rewriting `nido.conf`. A failed `/resume` keeps the
conversation loaded and refuses messages with a note until the user switches.

## Open questions for iteration

Each question includes the suggested default; override any before coding.

1. OpenCode live facts — Suggested: probe before writing parsers; confirm
   `stream_options`/stream usage, `usage.cost`/`usage.opencode.list_cost`, model
   fields (`type`/`api`/`limit`), the session header and `ses_<hex>` format, and
   that every offered Chat Completions model is translated by Console.
2. `.env` grammar edge cases — Suggested: root-only protection; strict
   `BadLine(line)` on malformed lines; last duplicate wins; minimal grammar (`#`,
   blank lines, optional `export`, quotes); process env overrides `.env`; decide
   CRLF preservation and empty-key handling. `grep`/`find_path` skip any `.env`.
3. Exact strings and spacing — Suggested: provider-change notice, top line and
   window title, resumed dim line, key prompt/cleared line, and `/help` wording
   go into `docs/behavior.md` with the code.
4. Plan size — Suggested: keep this file as the design; if implementation
   slices feel crowded, move "Runtime provider switching" to
   `plans/provider-switching.md` for slice 5.

## Defaults unless changed

- `provider` defaults to `llama.cpp`; values are `llama.cpp`, `opencode-zen`,
  `opencode-go`; old `nido.conf` files work untouched.
- No generic `openai` preset in this pass; adding one later is a preset plus
  tests.
- Chat Completions only; no Responses/Anthropic client.
- `.env` in the project root, process env wins, keys never in `nido.conf`.
  Keys are visible while typing; the line is erased after Enter; saved only
  after a successful setup/switch; masking is deferred.
- OpenCode Zen and Go share one capability definition; only URL layout differs.
- llama.cpp is the only provider with model loading and prompt progress in this
  pass; it covers local or remote servers via URL.
- A conversation carries provider and model: `/resume` restores them without
  rewriting `nido.conf`; `/new` uses the configured default; `/provider` and
  `/model` update the current conversation and saved preference; `/setup` is an
  explicit change that moves the conversation.
- Every provider change names the destination host; no silent fallback.
  `/provider` and `/resume` report errors immediately without waiting; only
  start-up waits for llama.cpp. Resume makes one quick model-list check.
- Required keys already in `.env`/environment are reused without prompting;
  switching away from a custom `api_key_env` clears the override, not the key.
- One stable session id per conversation, sent through the provider's
  `SessionField`; llama.cpp sends none, OpenCode uses
  `Header("x-opencode-session")`. Body fields (`session_id`,
  `prompt_cache_key`) are supported by the same mechanism when a preset opts in.
- Footer usage shows turn totals: `in` = total input, cached in parentheses,
  and reported cost when present (Go list cost labelled `list`); no
  conversation/session total.
- Cache/cost fields are parsed whenever present; no explicit `cache_control` or
  provider-routing overrides in this pass.
- Runtime switching is slice 5: `/provider` lists the three presets and reuses
  the model picker; `/model` stays within the active provider; no combined
  cross-provider list yet.
- Transcript schema stores `session_id` and `provider` directly; no migrations
  (no users yet); resume restores the stored provider/model.
