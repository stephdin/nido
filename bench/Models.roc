import http.Request
import http.Response
import pf.Http

## Finds a loaded model id on a llama.cpp server (`GET /models`).
Models :: [].{

	## The first model the server lists as `loaded`.
	loaded! : Str => Try(Str, [Failed(Str)])
	loaded! = |base_url| {
		url = "${base_url.drop_suffix("/")}/models"
		request = Request.from_method(GET).with_uri(url)
		response =
			match Http.send!(request, {}) {
				Ok(r) => r
				Err(Interrupted) => return Err(Failed("Interrupted while asking for models."))
				Err(_) => return Err(Failed("Could not reach the server at ${base_url}."))
			}
		if Response.status(response) != 200 {
			return Err(
				Failed(
					"The server at ${base_url} answered ${status_text(Response.status(response))}.",
				),
			)
		}
		body =
			match Str.from_utf8(Response.body(response)) {
				Ok(text) => text
				Err(_) => return Err(Failed("The server's answer is not valid UTF-8."))
			}
		loaded_from_json(body)
	}

	## Pick the first `loaded` model from a `/models` JSON body.
	loaded_from_json : Str -> Try(Str, [Failed(Str)])
	loaded_from_json = |body| {
		parsed : { data : List(Entry) }
		parsed =
			match Json.parse(body) {
				Ok(value) => value
				Err(_) => return Err(Failed("Could not decode the server's model list."))
			}
		loaded = parsed.data.keep_if(|model| model.status.value == "loaded")
		match loaded.first() {
			Ok(model) => Ok(model.id)
			Err(_) => Err(Failed("No loaded model at the server. Load one or pass --model."))
		}
	}
}

Entry := {
	id : Str,
	status : { value : Str },
}.{
	is_eq : _
	parser_for : _
}

status_text : U16 -> Str
status_text = |code| code.to_str()

# Tests

expect
	Models.loaded_from_json(
		"{\"data\":[{\"id\":\"a\",\"status\":{\"value\":\"unloaded\"}},{\"id\":\"b\",\"status\":{\"value\":\"loaded\"}}]}",
	)
		== Ok("b")

expect
	Models.loaded_from_json("{\"data\":[{\"id\":\"a\",\"status\":{\"value\":\"unloaded\"}}]}")
		.is_err()

expect Models.loaded_from_json("not json").is_err()
