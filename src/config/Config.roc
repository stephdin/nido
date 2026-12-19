import ./KeyValue
import "../assets/default.conf" as template_text : Str

## nido's settings in `nido.conf`. Pure: `adapters/ConfigFile` reads and writes the file.
Config :: [].{

	## `model` is the preferred model's id; nido writes it when the user picks one.
	## `statistics` shows the usage line after an answer.
	Settings : { url : Str, model : Try(Str, [Unset]), statistics : Bool, thinking : [Full, Collapsed], permissions : Permissions }

	## What the model may do with each tool: run it unasked, ask first, or not at all.
	Permissions : {
		read_file : Permission,
		list_dir : Permission,
		write_file : Permission,
		edit_file : Permission,
		run_command : Permission,
	}

	Permission : [Allow, Ask, Deny]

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
		statistics_set = KeyValue.set(url_set, "display.statistics", word_for(statistics_words, answers.statistics))
		KeyValue.set(statistics_set, "display.thinking", word_for(thinking_words, answers.thinking))
	}

	## The file with the answers of `/tools` set, the same way.
	with_permissions : Str, Permissions -> Str
	with_permissions = |text, p| {
		var $text = text
		for (tool, permission) in [("read_file", p.read_file), ("list_dir", p.list_dir), ("write_file", p.write_file), ("edit_file", p.edit_file), ("run_command", p.run_command)] {
			$text = KeyValue.set($text, "tools.${tool}", word_for(permission_words, permission))
		}
		$text
	}
}

statistics_words = [("yes", True), ("no", False)]

thinking_words = [("full", Full), ("collapsed", Collapsed)]

permission_words = [("allow", Allow), ("ask", Ask), ("deny", Deny)]

permission_keys = ["tools.read_file", "tools.list_dir", "tools.write_file", "tools.edit_file", "tools.run_command"]

settings = |text| {
	entries = KeyValue.parse(text, ["url", "model", "display.statistics", "display.thinking"].concat(permission_keys))?
	url = KeyValue.get(entries, "url") ? |_| MissingKey("url")
	model =
		match KeyValue.get(entries, "model") {
			Ok(id) if !id.is_empty() => Ok(id)
			_ => Err(Unset)
		}
	statistics = option(entries, "display.statistics", statistics_words, True)?
	thinking = option(entries, "display.thinking", thinking_words, Full)?
	permissions = {
		read_file: option(entries, "tools.read_file", permission_words, Allow)?,
		list_dir: option(entries, "tools.list_dir", permission_words, Allow)?,
		write_file: option(entries, "tools.write_file", permission_words, Ask)?,
		edit_file: option(entries, "tools.edit_file", permission_words, Ask)?,
		run_command: option(entries, "tools.run_command", permission_words, Ask)?,
	}
	Ok({ url, model, statistics, thinking, permissions })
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

defaults = { read_file: Allow, list_dir: Allow, write_file: Ask, edit_file: Ask, run_command: Ask }

expect Config.parse("# local\nurl = http://127.0.0.1:9931/v1\n") == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset), statistics: True, thinking: Full, permissions: defaults })

expect with_url("model = qwen3-8b") == Ok({ url: "u", model: Ok("qwen3-8b"), statistics: True, thinking: Full, permissions: defaults })

expect with_url("model =") == Ok({ url: "u", model: Err(Unset), statistics: True, thinking: Full, permissions: defaults })

expect with_url("display.statistics = no\ndisplay.thinking = collapsed") == Ok({ url: "u", model: Err(Unset), statistics: False, thinking: Collapsed, permissions: defaults })

expect with_url("tools.run_command = deny\ntools.read_file = ask").map_ok(|s| s.permissions) == Ok({ ..defaults, run_command: Deny, read_file: Ask })

expect with_url("tools.write_file = yes") == Err(BadConfig(BadValue(2, "tools.write_file", ["allow", "ask", "deny"])))

expect with_url("tools.search = allow") == Err(BadConfig(UnknownKey(2, "tools.search")))

expect
	Config.with_permissions("url = u\ntools.write_file = ask\n", { ..defaults, write_file: Allow })
		== "url = u\ntools.write_file = allow\ntools.read_file = allow\ntools.list_dir = allow\ntools.edit_file = ask\ntools.run_command = ask\n"

expect with_url("display.statistics = off") == Err(BadConfig(BadValue(2, "display.statistics", ["yes", "no"])))

expect with_url("display.thinking =") == Err(BadConfig(BadValue(2, "display.thinking", ["full", "collapsed"])))

expect Config.parse("# nothing\n") == Err(BadConfig(MissingKey("url")))

expect Config.parse("model_url = x") == Err(BadConfig(UnknownKey(1, "model_url")))

expect Config.parse(Config.template) == Ok({ url: "http://127.0.0.1:9931/v1", model: Err(Unset), statistics: True, thinking: Full, permissions: defaults })

expect Config.with_model("url = u\n", "q") == "url = u\nmodel = q\n"

expect
	Config.with_settings("# c\nurl = u\ndisplay.thinking = full\n", { url: "v", statistics: False, thinking: Collapsed })
		== "# c\nurl = v\ndisplay.thinking = collapsed\ndisplay.statistics = no\n"
