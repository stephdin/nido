## A llama.cpp server small enough to script: it lists three models, loads one,
## fails to load another and gives every message the same answer. Pure: a
## request and the state in, a response and the next state out.
FakeServer :: [].{

	Request : {
		method : Str,
		path : Str,
		body : Str,
	}

	## `failing`: every request gets a 503. `hidden`: the next model list leaves
	## `broken` out, which is how its load fails.
	State : {
		loaded : List(Str),
		failing : Bool,
		hidden : Bool,
	}

	start : State
	start = { loaded: ["alpha"], failing: False, hidden: False }

	## The whole HTTP response to one request, and the state after it.
	respond : State, Request -> { state : State, response : Str }
	respond = |state, request| {
		if state.failing {
			return { state, response: http("503 Service Unavailable", json_type, "out of order") }
		}
		if request.method == "GET" and request.path.ends_with("/models") {
			return {
				state: { ..state, hidden: False },
				response: http("200 OK", json_type, model_list(state)),
			}
		}
		if request.path.ends_with("/models/load") {
			next =
				if request.body.contains("broken") {
					{ ..state, hidden: True }
				} else {
					{ ..state, loaded: state.loaded.append("beta") }
				}
			return { state: next, response: http("200 OK", json_type, "{\"success\":true}") }
		}
		if request.path.ends_with("/chat/completions") {
			return { state, response: http("200 OK", "text/event-stream", answer) }
		}
		{ state, response: http("404 Not Found", json_type, "no such path") }
	}
}

json_type : Str
json_type = "application/json"

## One response per connection, so nothing is left open between requests.
http : Str, Str, Str -> Str
http = |status, content_type, body|
	Str.join_with(
		[
			"HTTP/1.1 ${status}",
			"Content-Type: ${content_type}",
			"Content-Length: ${body.count_utf8_bytes().to_str()}",
			"Connection: close",
			"",
			body,
		],
		"\r\n",
	)

model_list : FakeServer.State -> Str
model_list = |state| {
	shown = if (state.hidden) ["alpha", "beta"] else ["alpha", "beta", "broken"]
	entries = shown.map(|id| entry(id, state.loaded.contains(id)))
	"{\"data\":[${Str.join_with(entries, ",")}]}"
}

entry : Str, Bool -> Str
entry = |id, loaded| {
	status = if (loaded) "loaded" else "unloaded"
	"{\"id\":\"${id}\",\"status\":{\"value\":\"${status}\"},\"meta\":{\"n_ctx\":32768}}"
}

## A short thought, an answer in two pieces, then llama.cpp's timings.
answer : Str
answer =
	[
		"{\"choices\":[{\"delta\":{\"reasoning_content\":\"Someone says hello.\"}}]}",
		"{\"choices\":[{\"delta\":{\"content\":\"Hello \"}}]}",
		"{\"choices\":[{\"delta\":{\"content\":\"from the nest.\"}}]}",
		"{\"choices\":[{\"finish_reason\":\"stop\",\"delta\":{}}],\"timings\":${timings}}",
		"[DONE]",
	]
		.map(|event| "data: ${event}\n\n")
		|> Str.join_with("")

timings : Str
timings =
	Str.join_with(
		[
			"{\"cache_n\":200",
			"\"prompt_n\":1000",
			"\"prompt_ms\":500.0",
			"\"predicted_n\":20",
			"\"predicted_ms\":1000.0}",
		],
		",",
	)

# Tests

get : FakeServer.State, Str -> { state : FakeServer.State, response : Str }
get = |state, path| FakeServer.respond(state, { method: "GET", path, body: "" })

load : FakeServer.State, Str -> FakeServer.State
load = |state, id|
	FakeServer.respond(state, { method: "POST", path: "/models/load", body: id }).state

expect get(FakeServer.start, "/v1/models").response.contains("\"id\":\"broken\"")

expect load(FakeServer.start, "beta").loaded == ["alpha", "beta"]

# `broken` is gone from one list, then back.
expect !get(load(FakeServer.start, "broken"), "/v1/models").response.contains("broken")

expect !get(load(FakeServer.start, "broken"), "/v1/models").state.hidden

expect get({ ..FakeServer.start, failing: True }, "/v1/models").response.starts_with("HTTP/1.1 503")

expect get(FakeServer.start, "/nope").response.starts_with("HTTP/1.1 404")
