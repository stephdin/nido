import ./Transport

## The model list: `GET /models` (llama.cpp router mode).
Models :: [].{

	## A model's id, display name and load status (`loaded`, `unloaded`, ...).
	Model : { id : Str, name : Str, status : Str }

	## One entry of the response. `aliases` is missing on some servers.
	Entry := { id : Str, aliases : List(Str) ?? [], status : { value : Str } }.{
		is_eq : _
		parser_for : _
	}

	request : Str -> Transport.Request
	request = |base_url| { method: Get, url: "${base_url}/models", body: "" }

	## Read the server's response to [request]. The name is the first alias, else the id.
	parse_response : Transport.Response -> Try(List(Model), [BadStatus(U16, Str), InvalidJson(Str)])
	parse_response = |response| {
		if response.status != 200 {
			return Err(BadStatus(response.status, response.body))
		}
		parsed : { data : List(Entry) }
		parsed = Json.parse(response.body)?
		Ok(parsed.data.map(|m| { id: m.id, name: m.aliases.first() ?? m.id, status: m.status.value }))
	}

	## The first loaded model.
	first_loaded : List(Model) -> Try(Model, [NoneLoaded])
	first_loaded = |models| models.keep_if(|m| m.status == "loaded").first().map_err(|_| NoneLoaded)
}

# Real responses carry many more fields. Decoding must ignore them.
expect {
	body = "{\"object\":\"list\",\"data\":[{\"id\":\"a/b:Q8\",\"aliases\":[\"B\",\"B2\"],\"status\":{\"value\":\"loaded\",\"args\":[\"--jinja\"]},\"meta\":{\"n_ctx\":4096}},{\"id\":\"c\",\"aliases\":[],\"status\":{\"value\":\"unloaded\"}},{\"id\":\"d\",\"status\":{\"value\":\"unloaded\"}}]}"
	Models.parse_response({ status: 200, body })
		== Ok([
			{ id: "a/b:Q8", name: "B", status: "loaded" },
			{ id: "c", name: "c", status: "unloaded" },
			{ id: "d", name: "d", status: "unloaded" },
		])
}

expect Models.parse_response({ status: 500, body: "down" }) == Err(BadStatus(500, "down"))

expect Models.request("http://x/v1") == { method: Get, url: "http://x/v1/models", body: "" }

expect Models.first_loaded([{ id: "a", name: "a", status: "unloaded" }, { id: "b", name: "B", status: "loaded" }, { id: "c", name: "c", status: "loaded" }]) == Ok({ id: "b", name: "B", status: "loaded" })

expect Models.first_loaded([{ id: "a", name: "a", status: "unloaded" }]) == Err(NoneLoaded)
