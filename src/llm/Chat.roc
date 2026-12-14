import ./Nulls
import ./Transport

## Chat completions: `POST /chat/completions`, without streaming.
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

	## Every field is missing in some replies.
	ReplyMessage := {
		content : Str ?? "",
		reasoning_content : Str ?? "",
		tool_calls : List({ id : Str, function : { name : Str, arguments : Str } }) ?? [],
	}.{
		is_eq : _
		parser_for : _
	}

	## The request for the next answer to this conversation.
	## `tools` is a JSON array of tool definitions, or `""` for none.
	request : Str, { model : Str, messages : List(Message), tools : Str } -> Transport.Request
	request = |base_url, { model, messages, tools }| {
		tools_json = if (tools.is_empty()) "" else ",\"tools\":${tools}"
		{
			method: Post,
			url: "${base_url}/chat/completions",
			body: "{\"messages\":[${Str.join_with(messages.map(message_json), ",")}],\"model\":${Json.to_str(model)}${tools_json}}",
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

	## Read the server's response to [request].
	parse_response : Transport.Response -> Try(Reply, [BadStatus(U16, Str), InvalidJson(Str), NoChoices])
	parse_response = |response| {
		if response.status != 200 {
			return Err(BadStatus(response.status, response.body))
		}
		parsed : { choices : List({ message : ReplyMessage }) }
		parsed = Json.parse(Nulls.drop_fields(response.body))?
		choice = parsed.choices.first() ? |_| NoChoices
		message = choice.message
		Ok({
			content: message.content,
			reasoning: message.reasoning_content,
			tool_calls: message.tool_calls.map(|call| { id: call.id, name: call.function.name, arguments: call.function.arguments }),
		})
	}
}

ok = |body| { status: 200, body }

expect Chat.parse_response(ok("{\"choices\":[{\"index\":0,\"finish_reason\":\"stop\",\"message\":{\"role\":\"assistant\",\"content\":\"Hi.\",\"reasoning_content\":\"Greet.\"}}],\"usage\":{\"total_tokens\":3}}")) == Ok({ content: "Hi.", reasoning: "Greet.", tool_calls: [] })

expect Chat.parse_response(ok("{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"Hi.\"}}]}")) == Ok({ content: "Hi.", reasoning: "", tool_calls: [] })

expect Chat.parse_response(ok("{\"choices\":[]}")) == Err(NoChoices)

expect Chat.parse_response({ status: 400, body: "nope" }) == Err(BadStatus(400, "nope"))

expect {
	request = Chat.request("http://x/v1", { model: "m", messages: [User("say \"hi\"")], tools: "" })
	request == { method: Post, url: "http://x/v1/chat/completions", body: "{\"messages\":[{\"content\":\"say \\\"hi\\\"\",\"role\":\"user\"}],\"model\":\"m\"}" }
}

# Some servers send `"content": null` next to tool calls.
expect Chat.parse_response(ok("{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":null,\"reasoning_content\":\"Read it.\"}}]}")) == Ok({ content: "", reasoning: "Read it.", tool_calls: [] })

# A real reply from LFM3 1.7B via llama.cpp (reasoning shortened).
expect {
	body = "{\"choices\":[{\"finish_reason\":\"tool_calls\",\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\"\",\"reasoning_content\":\"Read the file.\",\"tool_calls\":[{\"type\":\"function\",\"function\":{\"name\":\"read_file\",\"arguments\":\"{\\\"path\\\":\\\"src/main.roc\\\"}\"},\"id\":\"ukfY6WpXlJfxd2Q3kRv0H5F5wqq38bCF\"}]}}],\"object\":\"chat.completion\"}"
	Chat.parse_response(ok(body))
		== Ok({
			content: "",
			reasoning: "Read the file.",
			tool_calls: [{ id: "ukfY6WpXlJfxd2Q3kRv0H5F5wqq38bCF", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }],
		})
}

expect Chat.message_json(System("Be brief.")) == "{\"content\":\"Be brief.\",\"role\":\"system\"}"

expect Chat.message_json(Assistant({ content: "Hi.", tool_calls: [] })) == "{\"content\":\"Hi.\",\"role\":\"assistant\"}"

expect {
	call = { id: "c1", name: "read_file", arguments: "{\"path\":\"a.roc\"}" }
	Chat.message_json(Assistant({ content: "", tool_calls: [call] }))
		== "{\"content\":\"\",\"role\":\"assistant\",\"tool_calls\":[{\"function\":{\"arguments\":\"{\\\"path\\\":\\\"a.roc\\\"}\",\"name\":\"read_file\"},\"id\":\"c1\",\"type\":\"function\"}]}"
}

expect Chat.message_json(Tool({ call_id: "c1", content: "File not found: a.roc" })) == "{\"content\":\"File not found: a.roc\",\"role\":\"tool\",\"tool_call_id\":\"c1\"}"

expect Chat.request("u", { model: "m", messages: [], tools: "[{}]" }).body == "{\"messages\":[],\"model\":\"m\",\"tools\":[{}]}"
