import ./Provider
import ./Transport

## The model list (`GET /models`) and loading a model (llama.cpp router mode).
Models :: [].{

	## `Unsupported`: the server omitted a status (OpenAI/OpenCode lists).
	## `Other` holds a status this version doesn't know.
	Status : [Loaded, Loading, Unloaded, Unsupported, Other(Str)]

	## `chat` is false when the entry advertises a non-chat model; missing means chat.
	Model : {
		id : Str,
		name : Str,
		status : Status,
		context_size : Try(U64, [Unknown]),
		chat : Bool,
	}

	## Every listed field is optional; `status`, `meta`, `limit` and `type` differ
	## between llama.cpp, OpenAI and OpenCode.
	Entry := {
		id : Str,
		aliases : Field(List(Str)),
		status : Field({ value : Str }),
		meta : Field({ n_ctx : Field(U64) }),
		context_length : Field(U64),
		limit : Field({ context : Field(U64) }),
		type : Field(Str),
	}.{
		is_eq : _
		parser_for : _
	}

	## OpenCode Go uses a string model status (`"beta"`), not llama.cpp's
	## load-state object; the loose decoder ignores `status`.
	LooseEntry := {
		id : Str,
		aliases : Field(List(Str)),
		meta : Field({ n_ctx : Field(U64) }),
		context_length : Field(U64),
		limit : Field({ context : Field(U64) }),
		type : Field(Str),
	}.{
		is_eq : _
		parser_for : _
	}

	## The list URL comes from the provider profile.
	request : Provider.Profile, Str -> Transport.Request
	request = |provider, base_url| {
		method: Get,
		url: Provider.models_url(provider, base_url),
		body: "",
		headers: [],
	}

	## The server's models, in its order. Unknown fields are ignored.
	parse_response : Transport.Response -> Try(List(Model), [BadStatus(U16, Str), InvalidJson(Str)])
	parse_response = |response| {
		if response.status != 200 {
			return Err(BadStatus(response.status, response.body))
		}

		parse_entries(response.body)
	}

	## The model with this id.
	find : List(Model), Str -> Try(Model, [Missing])
	find = |models, id| models.keep_if(|m| m.id == id).first().map_err(|_| Missing)

	## The models whose entries say they are chat models, in order.
	chat_only : List(Model) -> List(Model)
	chat_only = |models| models.keep_if(|model| model.chat)

	## `POST /models/load` sits at the server root, not under `/v1`.
	load_request : Str, Str -> Transport.Request
	load_request = |base_url, id| {
		method: Post,
		url: "${root(base_url)}/models/load",
		body: Json.to_str({ model: id }),
		headers: [],
	}

	## The server answers at once; the model's status then goes `loading` → `loaded`.
	parse_load_response : Transport.Response -> Try({}, [BadStatus(U16, Str)])
	parse_load_response = |response|
		if response.status == 200 {
			Ok({})
		} else {
			Err(BadStatus(response.status, response.body))
		}
}

## A JSON field that may be missing or `null`; missing and null mean absent.
Field(a) : Try(Try(a, [Null]), [Missing])

MetaField : Field({ n_ctx : Field(U64) })

LimitField : Field({ context : Field(U64) })

## `http://x:9931/v1` → `http://x:9931`.
root : Str -> Str
root = |base_url| base_url.drop_suffix("/").drop_suffix("/v1")

## `Entry` as nido uses it, named by its first alias, else its id.
model_of : Entry -> Models.Model
model_of = |entry| {
	id: entry.id,
	name: name_of(entry.aliases, entry.id),
	status: status_of(entry.status),
	context_size: context_size(entry.meta, entry.context_length, entry.limit),
	chat: chat_of(entry.type),
}

## Try llama.cpp's entry shape first, then the looser OpenCode Go one.
parse_entries : Str -> Try(List(Models.Model), [InvalidJson(Str)])
parse_entries = |body| {
	strict : Try({ data : List(Entry) }, [InvalidJson(Str)])
	strict = Json.parse(body)
	match strict {
		Ok(parsed) => Ok(parsed.data.map(model_of))
		Err(_) => {
			loose : { data : List(LooseEntry) }
			loose = Json.parse(body)?
			Ok(loose.data.map(loose_model_of))
		}
	}
}

loose_model_of : LooseEntry -> Models.Model
loose_model_of = |entry| {
	id: entry.id,
	name: name_of(entry.aliases, entry.id),
	status: Unsupported,
	context_size: context_size(entry.meta, entry.context_length, entry.limit),
	chat: chat_of(entry.type),
}

name_of : Field(List(Str)), Str -> Str
name_of = |aliases, id| {
	names =
		match aliases {
			Ok(Ok(list)) => list
			_ => []
		}
	names.first() ?? id
}

status_of : Field({ value : Str }) -> Models.Status
status_of = |status|
	match status {
		Ok(Ok({ value })) => status_word(value)
		_ => Unsupported
	}

status_word : Str -> Models.Status
status_word = |value|
	match value {
		"loaded" => Loaded
		"loading" => Loading
		"unloaded" => Unloaded
		other => Other(other)
	}

## Missing `type` means chat; OpenCode lists `"chat"`, `"embedding"`, `"image"`, etc.
chat_of : Field(Str) -> Bool
chat_of = |kind|
	match kind {
		Ok(Ok(text)) => text == "chat"
		_ => True
	}

## Context comes from llama.cpp's `meta.n_ctx`, then `context_length`, then
## OpenCode's `limit.context`; otherwise it stays `Unknown`.
context_size : MetaField, Field(U64), LimitField -> Try(U64, [Unknown])
context_size = |meta, context_length, limit| {
	meta_n_ctx =
		match meta {
			Ok(Ok(fields)) => fields.n_ctx
			_ => Err(Missing)
		}
	limit_context =
		match limit {
			Ok(Ok(limits)) => limits.context
			_ => Err(Missing)
		}
	first_known([meta_n_ctx, context_length, limit_context])
}

first_known : List(Field(U64)) -> Try(U64, [Unknown])
first_known = |candidates| {
	var $found = Err(Unknown)
	for candidate in candidates {
		match candidate {
			Ok(Ok(n)) =>
				match $found {
					Err(Unknown) => {
						$found = Ok(n)
					}
					Ok(_) => {}
				}
			_ => {}
		}
	}
	$found
}

# Tests

model = |id, status| { id, name: id, status, context_size: Err(Unknown), chat: True }

# Real responses carry many more fields. Decoding must ignore them.
expect {
	body = "{\"object\":\"list\",\"data\":[{\"id\":\"a/b:Q8\",\"aliases\":[\"B\",\"B2\"],\"status\":{\"value\":\"loaded\",\"args\":[\"--jinja\"]},\"context_length\":262144,\"meta\":{\"n_ctx\":4096,\"n_ctx_train\":262144}},{\"id\":\"c\",\"aliases\":[],\"status\":{\"value\":\"unloaded\"}},{\"id\":\"d\",\"status\":{\"value\":\"unloaded\"}}]}"
	Models.parse_response({ status: 200, body })
		== Ok([
			{ id: "a/b:Q8", name: "B", status: Loaded, context_size: Ok(4096), chat: True },
			{ id: "c", name: "c", status: Unloaded, context_size: Err(Unknown), chat: True },
			{ id: "d", name: "d", status: Unloaded, context_size: Err(Unknown), chat: True },
		])
}

# OpenAI list without status, aliases or context.
expect Models.parse_response({ status: 200, body: "{\"object\":\"list\",\"data\":[{\"id\":\"gpt-x\",\"object\":\"model\",\"owned_by\":\"openai\"}]}" })
	== Ok([{ id: "gpt-x", name: "gpt-x", status: Unsupported, context_size: Err(Unknown), chat: True }])

# An OpenCode Zen snapshot: chat and embedding entries carry type and limit.context.
expect {
	body = "{\"object\":\"list\",\"data\":[{\"id\":\"deepseek-v4.1-flash\",\"object\":\"model\",\"owned_by\":\"opencode\",\"name\":\"DeepSeek V4.1 Flash 1214\",\"type\":\"chat\",\"limit\":{\"context\":1000000,\"output\":384000},\"api\":{\"chat-completions\":{\"base_url\":\"https://opencode.ai/inference/openai/v1\"}},\"recommended_api\":\"chat-completions\",\"go\":{\"monthly_usage\":{\"go\":15}}},{\"id\":\"text-embedding-3-small\",\"object\":\"model\",\"owned_by\":\"opencode\",\"type\":\"embedding\",\"limit\":{\"context\":8192,\"output\":0},\"api\":{\"embeddings\":{\"base_url\":\"https://opencode.ai/inference/openai/v1\"}}}]}"
	parsed = Models.parse_response({ status: 200, body })
	chat_model = { id: "deepseek-v4.1-flash", name: "deepseek-v4.1-flash", status: Unsupported, context_size: Ok(1000000), chat: True }
	embedding_model = { id: "text-embedding-3-small", name: "text-embedding-3-small", status: Unsupported, context_size: Ok(8192), chat: False }
	parsed == Ok([chat_model, embedding_model]) and parsed.map_ok(Models.chat_only) == Ok([chat_model])
}

# Context fields in priority order: meta.n_ctx, context_length, limit.context.
expect {
	body = "{\"data\":[{\"id\":\"a\",\"meta\":{\"n_ctx\":4096},\"context_length\":262144,\"limit\":{\"context\":1000000}},{\"id\":\"b\",\"context_length\":262144,\"limit\":{\"context\":1000000}},{\"id\":\"c\",\"limit\":{\"context\":1000000}},{\"id\":\"d\"}]}"
	Models.parse_response({ status: 200, body }).map_ok(|models| models.map(|m| m.context_size))
		== Ok([Ok(4096), Ok(262144), Ok(1000000), Err(Unknown)])
}

# A missing or null status is Unsupported, not a decode error.
expect Models.parse_response({ status: 200, body: "{\"data\":[{\"id\":\"a\",\"status\":null},{\"id\":\"b\"}]}" }).map_ok(|models| models.map(|m| m.status))
	== Ok([Unsupported, Unsupported])

# OpenCode Go uses a string model status (`beta`); that is not llama.cpp's load state.
expect {
	body = "{\"object\":\"list\",\"data\":[{\"id\":\"deepseek-v4.1-flash\",\"object\":\"model\",\"name\":\"DeepSeek V4.1 Flash 1214\",\"type\":\"chat\",\"status\":\"beta\",\"limit\":{\"context\":1000000,\"output\":384000},\"go\":{\"monthly_usage\":{\"go\":15}}},{\"id\":\"text-embedding-3-small\",\"type\":\"embedding\",\"limit\":{\"context\":8192}}]}"
	chat_model = { id: "deepseek-v4.1-flash", name: "deepseek-v4.1-flash", status: Unsupported, context_size: Ok(1000000), chat: True }
	embedding_model = { id: "text-embedding-3-small", name: "text-embedding-3-small", status: Unsupported, context_size: Ok(8192), chat: False }
	Models.parse_response({ status: 200, body }) == Ok([chat_model, embedding_model])
}

expect Models.parse_response({ status: 500, body: "down" }) == Err(BadStatus(500, "down"))

expect Models.request(Provider.llama_cpp, "http://x/v1") == { method: Get, url: "http://x/v1/models", body: "", headers: [] }

expect Models.request(Provider.opencode_zen, "https://opencode.ai/inference/openai/v1") == { method: Get, url: "https://opencode.ai/inference/v1/models", body: "", headers: [] }

expect Models.find([model("a", Unloaded), model("b", Loaded)], "b") == Ok(model("b", Loaded))

expect Models.find([model("a", Unloaded)], "b") == Err(Missing)

expect Models.load_request("http://x/v1", "q") == { method: Post, url: "http://x/models/load", body: "{\"model\":\"q\"}", headers: [] }

expect root("http://x/v1/") == "http://x"

expect Models.parse_load_response({ status: 200, body: "{\"success\":true}" }) == Ok({})

expect Models.parse_load_response({ status: 404, body: "nope" }) == Err(BadStatus(404, "nope"))
