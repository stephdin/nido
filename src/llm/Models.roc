import ./Transport

## The model list: `GET /models` (llama.cpp router mode).
Models :: [].{

	## The context size is known only while the model is loaded.
	Model : { id : Str, name : Str, status : Str, context_size : Try(U64, [Unknown]) }

	## `aliases` is missing on some servers, `meta` on unloaded models.
	Entry := { id : Str, aliases : List(Str) ?? [], status : { value : Str }, meta : Try(Try({ n_ctx : U64 }, [Null]), [Missing]) }.{
		is_eq : _
		parser_for : _
	}

	request : Str -> Transport.Request
	request = |base_url| { method: Get, url: "${base_url}/models", body: "" }

	## The name is the first alias, else the id.
	parse_response : Transport.Response -> Try(List(Model), [BadStatus(U16, Str), InvalidJson(Str)])
	parse_response = |response| {
		if response.status != 200 {
			return Err(BadStatus(response.status, response.body))
		}

		parsed : { data : List(Entry) }
		parsed = Json.parse(response.body)?
		Ok(parsed.data.map(|m| { id: m.id, name: m.aliases.first() ?? m.id, status: m.status.value, context_size: context_size(m.meta) }))
	}

	first_loaded : List(Model) -> Try(Model, [NoneLoaded])
	first_loaded = |models| models.keep_if(|m| m.status == "loaded").first().map_err(|_| NoneLoaded)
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
			{ id: "a/b:Q8", name: "B", status: "loaded", context_size: Ok(4096) },
			{ id: "c", name: "c", status: "unloaded", context_size: Err(Unknown) },
			{ id: "d", name: "d", status: "unloaded", context_size: Err(Unknown) },
		])
}

expect Models.parse_response({ status: 500, body: "down" }) == Err(BadStatus(500, "down"))

expect Models.request("http://x/v1") == { method: Get, url: "http://x/v1/models", body: "" }

expect Models.first_loaded([model("a", "unloaded"), model("b", "loaded"), model("c", "loaded")]) == Ok(model("b", "loaded"))

expect Models.first_loaded([model("a", "unloaded")]) == Err(NoneLoaded)
