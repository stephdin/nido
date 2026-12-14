import ./Transport

## Chat completions: `POST /chat/completions`, streamed.
Chat :: [].{

	## A request from the model to run a tool. `arguments` is a JSON string,
	## decoded by whoever runs the tool.
	ToolCall : { id : Str, name : Str, arguments : Str }

	## One message in the conversation. A `Tool` message answers the tool call
	## with the same id.
	Message : [
		System(Str),
		User(Str),
		Assistant({ content : Str, tool_calls : List(ToolCall) }),
		Tool({ call_id : Str, content : Str }),
	]

	## The assistant's answer, the model's thinking and its tool calls. Each is
	## empty if the model sent none.
	Reply : { content : Str, reasoning : Str, tool_calls : List(ToolCall) }

	## A reply with nothing in it yet.
	empty : Reply
	empty = { content: "", reasoning: "", tool_calls: [] }

	## One piece of a streamed reply. Text pieces are appended. A tool call
	## arrives in fragments with the same `index`: the first has the `id` and
	## `name`, the rest add pieces of `arguments`.
	Delta : { content : Str, reasoning : Str, tool_calls : List({ index : U64, id : Str, name : Str, arguments : Str }) }

	## A field that may be missing or `null`. Json.parse can't apply a
	## default for `null` yet (roc#13616), so it decodes like this and
	## `value_or` picks the default.
	# TODO: Workaround for https://github.com/roc-lang/roc/issues/13616.
	# Json.parse fails on `null` for a field with a `??` default, and this
	# nested Try is how its parser handles `null` today. The maintainer plans
	# to allow `Try(_, [Null, Missing])` when the auto-generated parsers are
	# reworked. When that lands, flatten this; if `??` defaults then also
	# cover `null`, go back to them and drop `value_or`.
	Field(a) : Try(Try(a, [Null]), [Missing])

	## The `delta` object of a streamed chunk.
	DeltaMessage : {
		content : Field(Str),
		reasoning_content : Field(Str),
		tool_calls : Field(List(CallFragment)),
	}

	CallFragment : {
		index : U64,
		id : Field(Str),
		function : Field({ name : Field(Str), arguments : Field(Str) }),
	}

	## The streamed request for the next answer to this conversation.
	## `tools` is a JSON array of tool definitions, or `""` for none.
	request : Str, { model : Str, messages : List(Message), tools : Str } -> Transport.Request
	request = |base_url, { model, messages, tools }| {
		tools_json = if (tools.is_empty()) "" else ",\"tools\":${tools}"
		{
			method: Post,
			url: "${base_url}/chat/completions",
			body: "{\"messages\":[${Str.join_with(messages.map(message_json), ",")}],\"model\":${Json.to_str(model)},\"stream\":true${tools_json}}",
		}
	}

	## One message as the API expects it. The fields differ per role, so each
	## message is encoded on its own.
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
					tool_calls: tool_calls.map(|call| { id: call.id, type: "function", function: { name: call.name, arguments: call.arguments } }),
				})
			Tool({ call_id, content }) => Json.to_str({ role: "tool", tool_call_id: call_id, content })
		}

	## Decode the data of one streamed event. An event without choices (some
	## servers send usage that way) is an empty delta.
	parse_delta : Str -> Try(Delta, [InvalidJson(Str)])
	parse_delta = |event| {
		parsed : { choices : List({ delta : DeltaMessage }) }
		parsed = Json.parse(event)?
		match parsed.choices.first() {
			Ok(choice) => {
				d = choice.delta
				Ok({
					content: value_or(d.content, ""),
					reasoning: value_or(d.reasoning_content, ""),
					tool_calls: value_or(d.tool_calls, []).map(from_fragment),
				})
			}
			Err(_) => Ok({ content: "", reasoning: "", tool_calls: [] })
		}
	}

	## Add a delta to the reply received so far.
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
					$calls = $calls.append({ id: fragment.id, name: fragment.name, arguments: fragment.arguments })
				}
			}
		}
		{ content: reply.content.concat(delta.content), reasoning: reply.reasoning.concat(delta.reasoning), tool_calls: $calls }
	}
}

## The value of a field, or `default` if it is missing or `null`.
value_or : Chat.Field(a), a -> a
value_or = |field, default|
	match field {
		Ok(Ok(value)) => value
		_ => default
	}

from_fragment : Chat.CallFragment -> { index : U64, id : Str, name : Str, arguments : Str }
from_fragment = |f| {
	function = value_or(f.function, { name: Err(Missing), arguments: Err(Missing) })
	{ index: f.index, id: value_or(f.id, ""), name: value_or(function.name, ""), arguments: value_or(function.arguments, "") }
}

## Decode events and apply them in order.
replay = |events| {
	var $reply = Chat.empty
	for event in events {
		match Chat.parse_delta(event) {
			Ok(delta) => {
				$reply = Chat.apply($reply, delta)
			}
			Err(_) => {}
		}
	}
	$reply
}

expect Chat.parse_delta("{\"choices\":[{\"finish_reason\":null,\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":null}}]}") == Ok({ content: "", reasoning: "", tool_calls: [] })

expect Chat.parse_delta("{\"choices\":[{\"delta\":{\"reasoning_content\":\" to\"}}]}") == Ok({ content: "", reasoning: " to", tool_calls: [] })

# Some servers send `null` for fields they leave out.
expect Chat.parse_delta("{\"choices\":[{\"delta\":{\"content\":\"a\",\"reasoning_content\":null,\"tool_calls\":null}}]}") == Ok({ content: "a", reasoning: "", tool_calls: [] })

expect Chat.parse_delta("{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":null,\"function\":{\"name\":null,\"arguments\":\"}\"}}]}}]}") == Ok({ content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "}" }] })

expect Chat.parse_delta("{\"choices\":[],\"usage\":{\"total_tokens\":3}}") == Ok({ content: "", reasoning: "", tool_calls: [] })

expect Chat.parse_delta("{\"error\":{\"message\":\"boom\"}}").is_err()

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

expect {
	request = Chat.request("http://x/v1", { model: "m", messages: [User("say \"hi\"")], tools: "" })
	request == { method: Post, url: "http://x/v1/chat/completions", body: "{\"messages\":[{\"content\":\"say \\\"hi\\\"\",\"role\":\"user\"}],\"model\":\"m\",\"stream\":true}" }
}

expect Chat.message_json(System("Be brief.")) == "{\"content\":\"Be brief.\",\"role\":\"system\"}"

expect Chat.message_json(Assistant({ content: "Hi.", tool_calls: [] })) == "{\"content\":\"Hi.\",\"role\":\"assistant\"}"

expect {
	call = { id: "c1", name: "read_file", arguments: "{\"path\":\"a.roc\"}" }
	Chat.message_json(Assistant({ content: "", tool_calls: [call] }))
		== "{\"content\":\"\",\"role\":\"assistant\",\"tool_calls\":[{\"function\":{\"arguments\":\"{\\\"path\\\":\\\"a.roc\\\"}\",\"name\":\"read_file\"},\"id\":\"c1\",\"type\":\"function\"}]}"
}

expect Chat.message_json(Tool({ call_id: "c1", content: "File not found: a.roc" })) == "{\"content\":\"File not found: a.roc\",\"role\":\"tool\",\"tool_call_id\":\"c1\"}"

expect Chat.request("u", { model: "m", messages: [], tools: "[{}]" }).body == "{\"messages\":[],\"model\":\"m\",\"stream\":true,\"tools\":[{}]}"
