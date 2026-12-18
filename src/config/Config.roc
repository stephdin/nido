import ./KeyValue
import "../assets/default.conf" as template_text : Str

## nido's settings in `nido.conf`. Pure: `adapters/ConfigFile` reads and writes the file.
Config :: [].{

	## `model` is the preferred model's id; nido writes it when the user picks one.
	Settings : { url : Str, model : Try(Str, [Unset]) }

	## What nido writes when there is no `nido.conf` yet.
	template : Str
	template = template_text

	parse : Str -> Try(Settings, [BadConfig([BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str)])])
	parse = |text| settings(text).map_err(|e| BadConfig(e))

	## The file with `model` set; comments and the other lines stay as they are.
	with_model : Str, Str -> Str
	with_model = |text, id| KeyValue.set(text, "model", id)
}

settings = |text| {
	entries = KeyValue.parse(text, ["url", "model"])?
	url = KeyValue.get(entries, "url") ? |_| MissingKey("url")
	model =
		match KeyValue.get(entries, "model") {
			Ok(id) if !id.is_empty() => Ok(id)
			_ => Err(Unset)
		}
	Ok({ url, model })
}

# Tests

expect Config.parse("# local\nurl = http://127.0.0.1:9931/v1\n") == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset) })

expect Config.parse("url = u\nmodel = qwen3-8b") == Ok({ url: "u", model: Ok("qwen3-8b") })

expect Config.parse("url = u\nmodel =") == Ok({ url: "u", model: Err(Unset) })

expect Config.parse("# nothing\n") == Err(BadConfig(MissingKey("url")))

expect Config.parse("model_url = x") == Err(BadConfig(UnknownKey(1, "model_url")))

expect Config.parse(Config.template) == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset) })

expect Config.with_model("url = u\n", "q") == "url = u\nmodel = q\n"
