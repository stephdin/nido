import pf.Path
import ./KeyValue
import "../assets/default.conf" as template : Str

## Settings from `nido.conf` in the working directory. A missing file is
## created from `assets/default.conf`.
Config :: [].{
	path : Str
	path = "nido.conf"

	## `model` is the preferred model's id; nido writes it when the user picks one.
	Settings : { url : Str, model : Try(Str, [Unset]) }

	load! : () => Try(Settings, [ConfigUnreadable(Str), ConfigUnwritable(Str), BadConfig([BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str)])])
	load! = || {
		file = Path.utf8(path)
		text =
			match Path.read_utf8!(file) {
				Ok(content) => content
				Err(PathErr(err, _)) => {
					if err != NotFound {
						return Err(ConfigUnreadable(err.to_str()))
					}
					match Path.write_utf8!(file, template) {
						Ok({}) => template
						Err(PathErr(write_err, _)) => return Err(ConfigUnwritable(write_err.to_str()))
					}
				}
			}
		parse(text).map_err(|e| BadConfig(e))
	}

	## `Session.Ports.save_model!`. Writes only if the value changed.
	save_model! : Str => Try({}, [SaveFailed(Str)])
	save_model! = |id| {
		file = Path.utf8(path)
		text = Path.read_utf8!(file) ?? ""
		updated = KeyValue.set(text, "model", id)
		if updated == text {
			return Ok({})
		}
		match Path.write_utf8!(file, updated) {
			Ok({}) => Ok({})
			Err(PathErr(err, _)) => Err(SaveFailed(err.to_str()))
		}
	}

	parse : Str -> Try(Settings, [BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str)])
	parse = |text| {
		entries = KeyValue.parse(text, ["url", "model"])?
		url = KeyValue.get(entries, "url") ? |_| MissingKey("url")
		model =
			match KeyValue.get(entries, "model") {
				Ok(id) if !id.is_empty() => Ok(id)
				_ => Err(Unset)
			}
		Ok({ url, model })
	}
}

# Tests

expect Config.parse("# local\nurl = http://127.0.0.1:9931/v1\n") == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset) })

expect Config.parse("url = u\nmodel = qwen3-8b") == Ok({ url: "u", model: Ok("qwen3-8b") })

expect Config.parse("url = u\nmodel =") == Ok({ url: "u", model: Err(Unset) })

expect Config.parse("# nothing\n") == Err(MissingKey("url"))

expect Config.parse("model_url = x") == Err(UnknownKey(1, "model_url"))

expect Config.parse(template) == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset) })
