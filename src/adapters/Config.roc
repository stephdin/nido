import pf.Path
import ./Conf
import "../assets/default.conf" as template : Str

## Settings from `nido.conf` in the working directory. A missing file is
## created from `assets/default.conf`.
Config :: [].{
	path : Str
	path = "nido.conf"

	Settings : { url : Str }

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

	parse : Str -> Try(Settings, [BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str)])
	parse = |text| {
		entries = Conf.parse(text, ["url"])?
		url = Conf.get(entries, "url") ? |_| MissingKey("url")
		Ok({
			url,
		})
	}
}

# Tests

expect Config.parse("# local\nurl = http://127.0.0.1:9931/v1\n") == Ok({ url: "http://127.0.0.1:9931/v1" })

expect Config.parse("# nothing\n") == Err(MissingKey("url"))

expect Config.parse("model_url = x") == Err(UnknownKey(1, "model_url"))

expect Config.parse(template) == Ok({ url: "http://127.0.0.1:8080/v1" })
