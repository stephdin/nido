import ./KeyValue
import "../assets/default.conf" as template_text : Str

## nido's settings in `nido.conf`. Pure: `adapters/ConfigFile` reads and writes the file.
Config :: [].{

	## `model` is the preferred model's id; nido writes it when the user picks one.
	## `statistics` shows the usage line after an answer.
	Settings : { url : Str, model : Try(Str, [Unset]), statistics : Bool, thinking : [Full, Collapsed] }

	## What nido writes when there is no `nido.conf` yet.
	template : Str
	template = template_text

	parse : Str -> Try(Settings, [BadConfig([BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str), BadValue(U64, Str, List(Str))])])
	parse = |text| settings(text).map_err(|e| BadConfig(e))

	## The file with `model` set; comments and the other lines stay as they are.
	with_model : Str, Str -> Str
	with_model = |text, id| KeyValue.set(text, "model", id)

	## The file with the answers of `/setup` set, the same way.
	with_settings : Str, { url : Str, statistics : Bool, thinking : [Full, Collapsed] } -> Str
	with_settings = |text, answers| {
		url_set = KeyValue.set(text, "url", answers.url)
		statistics_set = KeyValue.set(url_set, "statistics", word_for(statistics_words, answers.statistics))
		KeyValue.set(statistics_set, "thinking", word_for(thinking_words, answers.thinking))
	}
}

statistics_words = [("yes", True), ("no", False)]

thinking_words = [("full", Full), ("collapsed", Collapsed)]

settings = |text| {
	entries = KeyValue.parse(text, ["url", "model", "statistics", "thinking"])?
	url = KeyValue.get(entries, "url") ? |_| MissingKey("url")
	model =
		match KeyValue.get(entries, "model") {
			Ok(id) if !id.is_empty() => Ok(id)
			_ => Err(Unset)
		}
	statistics = option(entries, "statistics", statistics_words, True)?
	thinking = option(entries, "thinking", thinking_words, Full)?
	Ok({ url, model, statistics, thinking })
}

## The value of the word set for `key`, or `default` if it isn't set.
option : List(KeyValue.Entry), Str, List((Str, a)), a -> Try(a, [BadValue(U64, Str, List(Str))])
option = |entries, key, words, default|
	match KeyValue.find(entries, key) {
		Err(Missing) => Ok(default)
		Ok(entry) =>
			match words.keep_if(|(word, _)| word == entry.value).first() {
				Ok((_, value)) => Ok(value)
				Err(_) => Err(BadValue(entry.line, key, words.map(|(word, _)| word)))
			}
	}

## The word for `value`; the lists above cover every value.
word_for = |words, value| words.keep_if(|(_, v)| v == value).first().map_ok(|(w, _)| w) ?? ""

# Tests

# The settings of a file with only `url = u` and these lines.
with_url = |lines| Config.parse("url = u\n${lines}")

expect Config.parse("# local\nurl = http://127.0.0.1:9931/v1\n") == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset), statistics: True, thinking: Full })

expect with_url("model = qwen3-8b") == Ok({ url: "u", model: Ok("qwen3-8b"), statistics: True, thinking: Full })

expect with_url("model =") == Ok({ url: "u", model: Err(Unset), statistics: True, thinking: Full })

expect with_url("statistics = no\nthinking = collapsed") == Ok({ url: "u", model: Err(Unset), statistics: False, thinking: Collapsed })

expect with_url("statistics = off") == Err(BadConfig(BadValue(2, "statistics", ["yes", "no"])))

expect with_url("thinking =") == Err(BadConfig(BadValue(2, "thinking", ["full", "collapsed"])))

expect Config.parse("# nothing\n") == Err(BadConfig(MissingKey("url")))

expect Config.parse("model_url = x") == Err(BadConfig(UnknownKey(1, "model_url")))

expect Config.parse(Config.template) == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset), statistics: True, thinking: Full })

expect Config.with_model("url = u\n", "q") == "url = u\nmodel = q\n"

expect
	Config.with_settings("# c\nurl = u\nthinking = full\n", { url: "v", statistics: False, thinking: Collapsed })
		== "# c\nurl = v\nthinking = collapsed\nstatistics = no\n"
