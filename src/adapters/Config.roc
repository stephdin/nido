import pf.Path

## Settings from `nido.json` in the working directory.
Config :: [].{
	path : Str
	path = "nido.json"

	load! : () => Try({ model_url : Str }, [ConfigMissing, ConfigInvalid(Str)])
	load! = || {
		json = Path.read_utf8!(Path.utf8(path)) ? |_| ConfigMissing
		parse(json)
	}

	parse : Str -> Try({ model_url : Str }, [ConfigMissing, ConfigInvalid(Str)])
	parse = |json| Json.parse(json).map_err(|InvalidJson(msg)| ConfigInvalid(msg))
}

# Tests

expect Config.parse("{\"model_url\": \"http://localhost:9931/v1\"}") == Ok({ model_url: "http://localhost:9931/v1" })

expect Config.parse("{}") == Err(ConfigInvalid("Missing field: model_url"))
