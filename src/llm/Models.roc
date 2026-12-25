import ./Transport

## The model list (`GET /models`) and loading a model (llama.cpp router mode).
Models :: [].{

	## `Other` holds a status this version doesn't know.
	Status : [Loaded, Loading, Unloaded, Other(Str)]

	## The context size is known only while the model is loaded.
	Model : {
		id : Str,
		name : Str,
		status : Status,
		context_size : Try(U64, [Unknown]),
	}

	## `aliases` is missing on some servers, `meta` on unloaded models.
	Entry := {
		id : Str,
		aliases : List(Str) ?? [],
		status : { value : Str },
		meta : Try(Try({ n_ctx : U64 }, [Null]), [Missing]),
	}.{
		is_eq : _
		parser_for : _
	}

	request : Str -> Transport.Request
	request = |base_url| { method: Get, url: "${base_url}/models", body: "", headers: [] }

	## The server's models, in its order.
	parse_response : Transport.Response -> Try(List(Model), [BadStatus(U16, Str), InvalidJson(Str)])
	parse_response = |response| {
		if response.status != 200 {
			return Err(BadStatus(response.status, response.body))
		}

		parsed : { data : List(Entry) }
		parsed = Json.parse(response.body)?
		Ok(parsed.data.map(model_of))
	}

	## The model with this id.
	find : List(Model), Str -> Try(Model, [Missing])
	find = |models, id| models.keep_if(|m| m.id == id).first().map_err(|_| Missing)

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

## `http://x:9931/v1` → `http://x:9931`.
root : Str -> Str
root = |base_url| base_url.drop_suffix("/").drop_suffix("/v1")

## An entry as nido uses it, named by its first alias, else its id.
model_of : Entry -> Models.Model
model_of = |m| {
	id: m.id,
	name: m.aliases.first() ?? m.id,
	status: status_of(m.status.value),
	context_size: context_size(m.meta),
}

status_of : Str -> Models.Status
status_of = |value|
	match value {
		"loaded" => Loaded
		"loading" => Loading
		"unloaded" => Unloaded
		other => Other(other)
	}

context_size = |meta|
	match meta {
		Ok(Ok({ n_ctx })) => Ok(n_ctx)
		_ => Err(Unknown)
	}

# Tests

model = |id, status| { id, name: id, status, context_size: Err(Unknown) }

# Real responses carry many more fields. Decoding must ignore them.
expect {
	body = "{\"object\":\"list\",\"data\":[{\"id\":\"a/b:Q8\",\"aliases\":[\"B\",\"B2\"],\"status\":{\"value\":\"loaded\",\"args\":[\"--jinja\"]},\"context_length\":262144,\"meta\":{\"n_ctx\":4096,\"n_ctx_train\":262144}},{\"id\":\"c\",\"aliases\":[],\"status\":{\"value\":\"unloaded\"}},{\"id\":\"d\",\"status\":{\"value\":\"unloaded\"}}]}"
	Models.parse_response({ status: 200, body })
		== Ok([
			{ id: "a/b:Q8", name: "B", status: Loaded, context_size: Ok(4096) },
			{ id: "c", name: "c", status: Unloaded, context_size: Err(Unknown) },
			{ id: "d", name: "d", status: Unloaded, context_size: Err(Unknown) },
		])
}

expect Models.parse_response({ status: 500, body: "down" }) == Err(BadStatus(500, "down"))

expect Models.request("http://x/v1") == { method: Get, url: "http://x/v1/models", body: "", headers: [] }

expect Models.find([model("a", Unloaded), model("b", Loaded)], "b") == Ok(model("b", Loaded))

expect Models.find([model("a", Unloaded)], "b") == Err(Missing)

expect Models.load_request("http://x/v1", "q") == { method: Post, url: "http://x/models/load", body: "{\"model\":\"q\"}", headers: [] }

expect root("http://x/v1/") == "http://x"

expect Models.parse_load_response({ status: 200, body: "{\"success\":true}" }) == Ok({})

expect Models.parse_load_response({ status: 404, body: "nope" }) == Err(BadStatus(404, "nope"))
