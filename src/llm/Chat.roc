import ./Transport

## Chat completions: `POST /chat/completions`, streamed.
Chat :: [].{

	## A request from the model to run a tool. `arguments` is a JSON string.
	ToolCall : {
		id : Str,
		name : Str,
		arguments : Str,
	}

	## A `Tool` message answers the tool call with the same id.
	Message : [
		System(Str),
		User(Str),
		Assistant({ content : Str, tool_calls : List(ToolCall) }),
		Tool({ call_id : Str, content : Str }),
	]

	## The answer, the model's thinking and its tool calls; each may be empty.
	Reply : {
		content : Str,
		reasoning : Str,
		tool_calls : List(ToolCall),
	}

	## A reply before anything arrived.
	empty : Reply
	empty = { content: "", reasoning: "", tool_calls: [] }

	## One piece of a streamed reply.
	Delta : {
		content : Str,
		reasoning : Str,
		tool_calls : List(Fragment),
	}

	## A tool call arrives in fragments with the same `index`: the first has
	## the `id` and `name`, the rest add `arguments`.
	Fragment : {
		index : U64,
		id : Str,
		name : Str,
		arguments : Str,
	}

	## How far llama.cpp has read the prompt, in tokens.
	Progress : {
		total : U64,
		cache : U64,
		processed : U64,
	}

	## llama.cpp's `timings`, sent with the last event of a reply.
	Timings : {
		cached : U64,
		prompt : U64,
		prompt_ms : F64,
		generated : U64,
		generated_ms : F64,
	}

	## One streamed event: a delta, plus progress or timings if llama.cpp sent them.
	Event : {
		delta : Delta,
		progress : Try(Progress, [NoProgress]),
		timings : Try(Timings, [NoTimings]),
	}

	## What to ask the model. `tools` is a JSON array of tool definitions, or
	## `""` for none.
	Input : {
		model : Str,
		messages : List(Message),
		tools : Str,
	}

	request : Str, Input -> Transport.Request
	request = |base_url, { model, messages, tools }| {
		messages_json = Str.join_with(messages.map(message_json), ",")
		fields = [
			"\"messages\":[${messages_json}]",
			"\"model\":${Json.to_str(model)}",
			"\"stream\":true",
			"\"return_progress\":true",
		]
		tools_field = if (tools.is_empty()) [] else ["\"tools\":${tools}"]
		{
			method: Post,
			url: "${base_url}/chat/completions",
			body: "{${Str.join_with(fields.concat(tools_field), ",")}}",
			headers: [],
		}
	}

	## Decode the data of one streamed event. No choices means an empty delta;
	## a server error event gives its message.
	parse_event : Str -> Try(Event, [InvalidJson(Str), ServerErr(Str)])
	parse_event = |event| {
		parsed : {
			choices : Field(List({ delta : DeltaJson })),
			error : Field(ErrorJson),
			prompt_progress : Field(Progress),
			timings : Field(TimingsJson),
		}
		parsed = Json.parse(event)?

		match parsed.error {
			Ok(Ok(e)) => {
				message = value_or(e.message, "")
				return Err(ServerErr(if (message.is_empty()) "unknown error" else message))
			}
			_ => {}
		}

		choices = value_or(parsed.choices, [])
		delta =
			match choices.first() {
				Ok({ delta: d }) => {
					content: value_or(d.content, ""),
					reasoning: value_or(d.reasoning_content, ""),
					tool_calls: value_or(d.tool_calls, []).map(from_fragment),
				}
				Err(_) => { content: "", reasoning: "", tool_calls: [] }
			}
		progress =
			match parsed.prompt_progress {
				Ok(Ok(p)) => Ok(p)
				_ => Err(NoProgress)
			}
		timings =
			match parsed.timings {
				Ok(Ok(t)) =>
					Ok({
						cached: t.cache_n,
						prompt: t.prompt_n,
						prompt_ms: t.prompt_ms,
						generated: t.predicted_n,
						generated_ms: t.predicted_ms,
					})
				_ => Err(NoTimings)
			}

		Ok({ delta, progress, timings })
	}

	## The OpenAI JSON shape of a message, as sent and stored.
	message_json : Message -> Str
	message_json = |message|
		match message {
			System(content) => Json.to_str({ role: "system", content })
			User(content) => Json.to_str({ role: "user", content })
			Assistant({ content, tool_calls: [] }) => Json.to_str({ role: "assistant", content })
			Assistant({ content, tool_calls }) =>
				Json.to_str({
					role: "assistant",
					content,
					tool_calls: tool_calls.map(call_json),
				})
			Tool({ call_id, content }) =>
				Json.to_str({ role: "tool", tool_call_id: call_id, content })
		}

	## Decode a stored message: the inverse of `message_json`. A missing content
	## is empty; an unknown role or wrong shape is `BadMessage`.
	parse_message : Str -> Try(Message, [InvalidJson(Str), BadMessage(Str)])
	parse_message = |text| {
		parsed : StoredMessage
		parsed = Json.parse(text)?
		content = value_or(parsed.content, "")
		match parsed.role {
			"system" => Ok(System(content))
			"user" => Ok(User(content))
			"assistant" => {
				calls = value_or(parsed.tool_calls, [])
				Ok(Assistant({ content, tool_calls: calls.map(stored_call) }))
			}
			"tool" =>
				match parsed.tool_call_id {
					Ok(Ok(id)) => Ok(Tool({ call_id: id, content }))
					_ => Err(BadMessage("A tool message needs a tool_call_id."))
				}
			other => Err(BadMessage("Unknown message role: ${other}."))
		}
	}

	## Tool call fragments with the same `index` join into one call.
	apply : Reply, Delta -> Reply
	apply = |reply, delta| {
		var $calls = reply.tool_calls
		for fragment in delta.tool_calls {
			match $calls.get(fragment.index) {
				Ok(call) => {
					$calls = $calls.set(
						fragment.index,
						{
							id: if (call.id.is_empty()) fragment.id else call.id,
							name: if (call.name.is_empty()) fragment.name else call.name,
							arguments: call.arguments.concat(fragment.arguments),
						},
					) ?? $calls
				}
				Err(_) => {
					$calls = $calls.append({
						id: fragment.id,
						name: fragment.name,
						arguments: fragment.arguments,
					})
				}
			}
		}
		{
			content: reply.content.concat(delta.content),
			reasoning: reply.reasoning.concat(delta.reasoning),
			tool_calls: $calls,
		}
	}
}

## A JSON field that may be missing or `null`; `value_or` picks a default.
# TODO: flatten once roc#13616 lands (a `??` default fails on `null`).
Field(a) : Try(Try(a, [Null]), [Missing])

## A server error event: `{"error": {"message": "..."}}`.
ErrorJson : { message : Field(Str) }

## The JSON shapes of llama.cpp's stream, decoded into `Delta` and `Timings`.
DeltaJson : {
	content : Field(Str),
	reasoning_content : Field(Str),
	tool_calls : Field(List(FragmentJson)),
}

FragmentJson : {
	index : U64,
	id : Field(Str),
	function : Field({ name : Field(Str), arguments : Field(Str) }),
}

TimingsJson : {
	cache_n : U64,
	prompt_n : U64,
	prompt_ms : F64,
	predicted_n : U64,
	predicted_ms : F64,
}

## The OpenAI shape of a tool call: the name and arguments under `function`.
CallJson : {
	id : Str,
	type : Str,
	function : { name : Str, arguments : Str },
}

## A stored message, with every field that a role may leave out optional.
StoredMessage : {
	role : Str,
	content : Field(Str),
	tool_calls : Field(List(StoredCall)),
	tool_call_id : Field(Str),
}

StoredCall : {
	id : Field(Str),
	function : Field(StoredFunction),
}

StoredFunction : { name : Field(Str), arguments : Field(Str) }

## A stored tool call as `ToolCall`; missing parts are empty.
stored_call : StoredCall -> ToolCall
stored_call = |call| {
	function = value_or(call.function, { name: Err(Missing), arguments: Err(Missing) })
	{
		id: value_or(call.id, ""),
		name: value_or(function.name, ""),
		arguments: value_or(function.arguments, ""),
	}
}

## A tool call as the server expects it back.
call_json : ToolCall -> CallJson
call_json = |call| {
	id: call.id,
	type: "function",
	function: { name: call.name, arguments: call.arguments },
}

value_or : Field(a), a -> a
value_or = |field, default|
	match field {
		Ok(Ok(value)) => value
		_ => default
	}

from_fragment : FragmentJson -> Fragment
from_fragment = |f| {
	function = value_or(f.function, { name: Err(Missing), arguments: Err(Missing) })
	{
		index: f.index,
		id: value_or(f.id, ""),
		name: value_or(function.name, ""),
		arguments: value_or(function.arguments, ""),
	}
}

# Tests

# Decode events and apply them in order.
replay = |events| {
	var $reply = Chat.empty
	for event in events {
		match Chat.parse_event(event) {
			Ok({ delta, .. }) => {
				$reply = Chat.apply($reply, delta)
			}
			Err(_) => {}
		}
	}
	$reply
}

delta_of = |event| Chat.parse_event(event).map_ok(|e| e.delta)

# request and message_json

# The golden llama.cpp request body: capability gating must never change it.
expect {
	input = {
		model: "qwen3-8b",
		messages: [System("Be brief."), User("hi"), Assistant({ content: "", tool_calls: [] })],
		tools: "[{\"type\":\"function\",\"function\":{\"name\":\"read_file\",\"parameters\":{}}}]",
	}
	Chat.request("http://127.0.0.1:9931/v1", input).body
		== "{\"messages\":[{\"content\":\"Be brief.\",\"role\":\"system\"},{\"content\":\"hi\",\"role\":\"user\"},{\"content\":\"\",\"role\":\"assistant\"}],\"model\":\"qwen3-8b\",\"stream\":true,\"return_progress\":true,\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"read_file\",\"parameters\":{}}}]}"
}

expect {
	request = Chat.request("http://x/v1", { model: "m", messages: [User("say \"hi\"")], tools: "" })
	request == { method: Post, url: "http://x/v1/chat/completions", body: "{\"messages\":[{\"content\":\"say \\\"hi\\\"\",\"role\":\"user\"}],\"model\":\"m\",\"stream\":true,\"return_progress\":true}", headers: [] }
}

expect Chat.request("u", { model: "m", messages: [], tools: "[{}]" }).body == "{\"messages\":[],\"model\":\"m\",\"stream\":true,\"return_progress\":true,\"tools\":[{}]}"

expect Chat.message_json(System("Be brief.")) == "{\"content\":\"Be brief.\",\"role\":\"system\"}"

expect Chat.message_json(Assistant({ content: "Hi.", tool_calls: [] })) == "{\"content\":\"Hi.\",\"role\":\"assistant\"}"

expect {
	call = { id: "c1", name: "read_file", arguments: "{\"path\":\"a.roc\"}" }
	Chat.message_json(Assistant({ content: "", tool_calls: [call] }))
		== "{\"content\":\"\",\"role\":\"assistant\",\"tool_calls\":[{\"function\":{\"arguments\":\"{\\\"path\\\":\\\"a.roc\\\"}\",\"name\":\"read_file\"},\"id\":\"c1\",\"type\":\"function\"}]}"
}

expect Chat.message_json(Tool({ call_id: "c1", content: "File not found: a.roc" })) == "{\"content\":\"File not found: a.roc\",\"role\":\"tool\",\"tool_call_id\":\"c1\"}"

# parse_message is the inverse of message_json.
round_trip = |message| Chat.parse_message(Chat.message_json(message)) == Ok(message)

expect round_trip(System("Be brief."))

expect round_trip(User("say \"hi\""))

expect round_trip(Assistant({ content: "Hi.", tool_calls: [] }))

expect round_trip(Assistant({ content: "", tool_calls: [{ id: "c1", name: "read_file", arguments: "{\"path\":\"a.roc\"}" }] }))

expect round_trip(Tool({ call_id: "c1", content: "File not found: a.roc" }))

expect Chat.parse_message("not json").is_err()

expect Chat.parse_message("{\"role\":\"nope\",\"content\":\"x\"}") == Err(BadMessage("Unknown message role: nope."))

expect Chat.parse_message("{\"role\":\"tool\",\"content\":\"x\"}") == Err(BadMessage("A tool message needs a tool_call_id."))

# parse_event

expect Chat.parse_event("{\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}") == Ok({ delta: { content: "Hi", reasoning: "", tool_calls: [] }, progress: Err(NoProgress), timings: Err(NoTimings) })

expect delta_of("{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null}}]}") == Ok({ content: "", reasoning: "", tool_calls: [] })

expect delta_of("{\"choices\":[{\"delta\":{\"reasoning_content\":\" to\"}}]}") == Ok({ content: "", reasoning: " to", tool_calls: [] })

# Some servers send `null` for fields they leave out.
expect delta_of("{\"choices\":[{\"delta\":{\"content\":\"a\",\"reasoning_content\":null,\"tool_calls\":null}}]}") == Ok({ content: "a", reasoning: "", tool_calls: [] })

expect delta_of("{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":null,\"arguments\":\"}\"}}]}}]}") == Ok({ content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "}" }] })

expect delta_of("{\"choices\":[],\"usage\":{\"total_tokens\":3}}") == Ok({ content: "", reasoning: "", tool_calls: [] })

expect Chat.parse_event("{\"error\":{\"message\":\"boom\"}}") == Err(ServerErr("boom"))

expect Chat.parse_event("{\"error\":{}}") == Err(ServerErr("unknown error"))

# Progress arrives with an empty delta while the prompt is read.
expect Chat.parse_event("{\"choices\":[{\"delta\":{\"role\":\"assistant\",\"content\":null}}],\"prompt_progress\":{\"total\":1335,\"cache\":0,\"processed\":819,\"time_ms\":14742}}").map_ok(|e| e.progress) == Ok(Ok({ total: 1335, cache: 0, processed: 819 }))

# The last event of a real stream from llama.cpp.
expect
	Chat.parse_event("{\"choices\":[{\"finish_reason\":\"length\",\"index\":0,\"delta\":{}}],\"object\":\"chat.completion.chunk\",\"timings\":{\"cache_n\":0,\"prompt_n\":11,\"prompt_ms\":351.857,\"prompt_per_token_ms\":31.987000000000002,\"prompt_per_second\":31.262700472066776,\"predicted_n\":20,\"predicted_ms\":1195.387,\"predicted_per_token_ms\":62.91510526315789,\"predicted_per_second\":15.89443418742215}}").map_ok(|e| e.timings)
		== Ok(Ok({ cached: 0, prompt: 11, prompt_ms: 351.857, generated: 20, generated_ms: 1195.387 }))

# apply

expect replay(["{\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}", "{\"choices\":[{\"delta\":{\"content\":\" there.\"}}]}"]) == { content: "Hi there.", reasoning: "", tool_calls: [] }

# A real stream from LFM3 1.7B via llama.cpp (extra fields removed).
expect {
	events = [
		"{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null}}]}",
		"{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"reasoning_content\":\"Read it.\"}}]}",
		"{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"JPnZ\",\"type\":\"function\",\"function\":{\"name\":\"read_file\",\"arguments\":\"{\"}}]}}]}",
		"{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"path\\\":\\\"\"}}]}}]}",
		"{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"src/main.roc\"}}]}}]}",
		"{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"}\"}}]}}]}",
		"{\"choices\":[{\"finish_reason\":\"tool_calls\",\"index\":0,\"delta\":{}}]}",
	]
	replay(events)
		== {
			content: "",
			reasoning: "Read it.",
			tool_calls: [{ id: "JPnZ", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }],
		}
}

# Two calls in one reply, their fragments interleaved.
expect {
	frag = |index, id, name, arguments| { content: "", reasoning: "", tool_calls: [{ index, id, name, arguments }] }
	reply =
		Chat.empty
			|> Chat.apply(frag(0, "a", "read_file", "{\"path\":"))
			|> Chat.apply(frag(1, "b", "list_dir", "{"))
			|> Chat.apply(frag(0, "", "", "\"x\"}"))
			|> Chat.apply(frag(1, "", "", "}"))
	reply.tool_calls == [{ id: "a", name: "read_file", arguments: "{\"path\":\"x\"}" }, { id: "b", name: "list_dir", arguments: "{}" }]
}
