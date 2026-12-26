import ./KeyValue
import ../agent/Tools
import ../llm/Provider

## nido's settings in `nido.conf`. Pure: `adapters/ConfigFile` reads and writes the file.
Config :: [].{

	## How answers show. `statistics` adds the usage line after an answer;
	## `Collapsed` shows the reasoning as one line that counts.
	Display : { statistics : Bool, thinking : [Full, Collapsed] }

	## The env var name for the API key, when overridden; `Unset` uses the
	## provider's default variable.
	KeyEnv : Try(Str, [Unset])

	## What `/setup` resolves to: the provider, its URL and how answers show.
	Setup : {
		provider : Provider.Profile,
		url : Str,
		display : Display,
	}

	## Shaped like the file: `display` holds the `display.*` keys, `permissions`
	## the `tools.*` keys. `model` is the preferred model's id; nido writes it
	## when the user picks one. `provider` defaults to llama.cpp; `api_key_env`
	## overrides the provider's default key variable.
	Settings : {
		provider : Provider.Profile,
		url : Str,
		api_key_env : KeyEnv,
		model : Try(Str, [Unset]),
		display : Display,
		permissions : Tools.Permissions,
	}

	## What `/provider` resolves to: the config word, the URL and the model id.
	Chosen : {
		provider : Str,
		url : Str,
		model : Str,
	}

	## Writes to `nido.conf`: the preferred model, `/provider`'s answers, the
	## `/setup` answers, the permissions.
	Save : {
		model! : Str => Try({}, [SaveFailed(Str)]),
		provider! : Chosen => Try({}, [SaveFailed(Str)]),
		settings! : Setup => Try({}, [SaveFailed(Str)]),
		permissions! : Tools.Permissions => Try({}, [SaveFailed(Str)]),
	}

	## What nido writes when there is no `nido.conf` yet.
	template : Str
	template =
		\\# nido settings: one `key = value` per line, # starts a comment.
		\\
		\\# The provider profile: llama.cpp, opencode-zen or opencode-go.
		\\provider = llama.cpp
		\\
		\\# The server's OpenAI-compatible API. Use 127.0.0.1, not localhost.
		\\url = http://127.0.0.1:9931/v1
		\\
		\\# The preferred model's id. nido sets it when you pick one.
		\\model =
		\\
		\\# The environment variable holding the API key, when not the provider's default.
		\\# Leave empty to use the provider's default; keys belong in .env, never here.
		\\api_key_env =
		\\
		\\# Statistics after each answer (tokens, speed, context): yes or no.
		\\display.statistics = yes
		\\
		\\# The model's thinking: full (streamed, dimmed) or collapsed (one line shows progress).
		\\display.thinking = full
		\\
		\\# What the model may do with each tool: allow (without asking), ask, or deny (turned off).
		\\# /tools changes these. allow for run_command means any command runs without asking.
		\\tools.read_file = allow
		\\tools.list_dir = allow
		\\tools.grep = allow
		\\tools.find_path = allow
		\\tools.write_file = ask
		\\tools.edit_file = ask
		\\tools.delete_path = ask
		\\tools.move_path = ask
		\\tools.run_command = ask
		\\

	## What is wrong in the file, with the line number. `BadValue` lists the allowed words.
	Error : [
		BadLine(U64),
		UnknownKey(U64, Str),
		DuplicateKey(U64, Str),
		MissingKey(Str),
		BadValue(U64, Str, List(Str)),
		EmptyValue(U64, Str),
	]

	## The settings in the file; a missing key gets its default (except `url`).
	parse : Str -> Try(Settings, [BadConfig(Error)])
	parse = |text| settings(text).map_err(|e| BadConfig(e))

	## The file with `model` set; comments and the other lines stay as they are.
	with_model : Str, Str -> Str
	with_model = |text, id| KeyValue.set(text, "model", id)

	## The file with `/provider`'s answers set: the config word, the URL and the
	## model. A provider change clears `api_key_env`, so the target uses its
	## default variable; the URL of an OpenCode preset is its built-in one.
	with_provider : Str, Chosen -> Str
	with_provider = |text, answers| {
		old_provider =
			match settings(text) {
				Ok(old) => old.provider.name
				Err(_) => Provider.llama_cpp.name
			}
		provider_set = KeyValue.set(text, "provider", answers.provider)
		url_set = KeyValue.set(provider_set, "url", answers.url)
		model_set = KeyValue.set(url_set, "model", answers.model)
		if answers.provider != old_provider {
			KeyValue.set(model_set, "api_key_env", "")
		} else {
			model_set
		}
	}

	## The file with the answers of `/setup` set, the same way. Changing the
	## provider clears `api_key_env`, so the target uses its default variable;
	## saved `.env` keys stay.
	with_settings : Str, Setup -> Str
	with_settings = |text, answers| {
		provider = answers.provider.name
		old_provider =
			match settings(text) {
				Ok(old) => old.provider.name
				Err(_) => Provider.llama_cpp.name
			}
		statistics = word_for(statistics_words, answers.display.statistics)
		thinking = word_for(thinking_words, answers.display.thinking)
		url_set = KeyValue.set(text, "url", answers.url)
		provider_set = KeyValue.set(url_set, "provider", provider)
		cleared =
			if provider != old_provider {
				KeyValue.set(provider_set, "api_key_env", "")
			} else {
				provider_set
			}
		statistics_set = KeyValue.set(cleared, "display.statistics", statistics)
		KeyValue.set(statistics_set, "display.thinking", thinking)
	}

	## The file with the answers of `/tools` set, the same way.
	with_permissions : Str, Tools.Permissions -> Str
	with_permissions = |text, permissions| {
		var $text = text
		for { tool, permission } in permissions {
			word = word_for(permission_words, permission)
			$text = KeyValue.set($text, permission_key(tool), word)
		}
		$text
	}
}

statistics_words = [("yes", True), ("no", False)]

thinking_words = [("full", Full), ("collapsed", Collapsed)]

permission_words = [("allow", Allow), ("ask", Ask), ("deny", Deny)]

## The key of a tool's permission: `tools.read_file`.
permission_key : Str -> Str
permission_key = |tool| "tools.${tool}"

settings = |text| {
	permission_keys = Tools.all.map(|tool| permission_key(tool.name))
	keys =
		["provider", "url", "model", "api_key_env"]
			.concat(["display.statistics", "display.thinking"])
			.concat(permission_keys)
	entries = KeyValue.parse(text, keys)?
	provider =
		match KeyValue.find(entries, "provider") {
			Err(Missing) => Provider.llama_cpp
			Ok(entry) => {
				match Provider.from_word(entry.value) {
					Ok(found) => found
					Err(Unknown) => return Err(BadValue(entry.line, "provider", Provider.names))
				}
			}
		}
	url_entry = KeyValue.find(entries, "url") ? |_| MissingKey("url")
	if url_entry.value.is_empty() {
		return Err(EmptyValue(url_entry.line, "url"))
	}
	url = url_entry.value
	model =
		match KeyValue.get(entries, "model") {
			Ok(id) if !id.is_empty() => Ok(id)
			_ => Err(Unset)
		}
	api_key_env =
		match KeyValue.get(entries, "api_key_env") {
			Ok(name) if !name.is_empty() => Ok(name)
			_ => Err(Unset)
		}
	statistics = option(entries, "display.statistics", statistics_words, True)?
	thinking = option(entries, "display.thinking", thinking_words, Full)?
	var $permissions = []
	for tool in Tools.all {
		permission = option(entries, permission_key(tool.name), permission_words, tool.default)?
		$permissions = $permissions.append({ tool: tool.name, permission })
	}
	Ok({
		provider,
		url,
		api_key_env,
		model,
		display: { statistics, thinking },
		permissions: $permissions,
	})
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

defaults = Tools.defaults

# The defaults with one tool's permission changed.
with_tool = |p, name, permission| p.map(|entry| if (entry.tool == name) { tool: name, permission } else entry)

expect Config.parse("# local\nurl = http://127.0.0.1:9931/v1\n") == Ok({ provider: Provider.llama_cpp, url: "http://127.0.0.1:9931/v1", api_key_env: Err(Unset), model: Err(Unset), display: { statistics: True, thinking: Full }, permissions: defaults })

expect with_url("model = qwen3-8b") == Ok({ provider: Provider.llama_cpp, url: "u", api_key_env: Err(Unset), model: Ok("qwen3-8b"), display: { statistics: True, thinking: Full }, permissions: defaults })

expect with_url("model =") == Ok({ provider: Provider.llama_cpp, url: "u", api_key_env: Err(Unset), model: Err(Unset), display: { statistics: True, thinking: Full }, permissions: defaults })

expect with_url("display.statistics = no\ndisplay.thinking = collapsed") == Ok({ provider: Provider.llama_cpp, url: "u", api_key_env: Err(Unset), model: Err(Unset), display: { statistics: False, thinking: Collapsed }, permissions: defaults })

expect with_url("tools.run_command = deny\ntools.read_file = ask").map_ok(|s| s.permissions) == Ok(defaults |> with_tool("run_command", Deny) |> with_tool("read_file", Ask))

expect with_url("tools.grep = deny\ntools.find_path = ask").map_ok(|s| s.permissions) == Ok(defaults |> with_tool("grep", Deny) |> with_tool("find_path", Ask))

expect with_url("tools.delete_path = allow\ntools.move_path = deny").map_ok(|s| s.permissions) == Ok(defaults |> with_tool("delete_path", Allow) |> with_tool("move_path", Deny))

expect with_url("tools.write_file = yes") == Err(BadConfig(BadValue(2, "tools.write_file", ["allow", "ask", "deny"])))

expect with_url("tools.search = allow") == Err(BadConfig(UnknownKey(2, "tools.search")))

expect
	Config.with_permissions("url = u\ntools.write_file = ask\n", with_tool(defaults, "write_file", Allow))
		== "url = u\ntools.write_file = allow\ntools.read_file = allow\ntools.list_dir = allow\ntools.grep = allow\ntools.find_path = allow\ntools.edit_file = ask\ntools.delete_path = ask\ntools.move_path = ask\ntools.run_command = ask\n"

expect with_url("display.statistics = off") == Err(BadConfig(BadValue(2, "display.statistics", ["yes", "no"])))

expect with_url("display.thinking =") == Err(BadConfig(BadValue(2, "display.thinking", ["full", "collapsed"])))

expect Config.parse("# nothing\n") == Err(BadConfig(MissingKey("url")))

expect Config.parse("url =\n") == Err(BadConfig(EmptyValue(1, "url")))

expect Config.parse("model_url = x") == Err(BadConfig(UnknownKey(1, "model_url")))

expect Config.parse(Config.template) == Ok({ provider: Provider.llama_cpp, url: "http://127.0.0.1:9931/v1", api_key_env: Err(Unset), model: Err(Unset), display: { statistics: True, thinking: Full }, permissions: defaults })

expect Config.template.ends_with("tools.run_command = ask\n")

expect Config.with_model("url = u\n", "q") == "url = u\nmodel = q\n"

expect
	Config.with_settings("# c\nurl = u\ndisplay.thinking = full\n", { provider: Provider.llama_cpp, url: "v", display: { statistics: False, thinking: Collapsed } })
		== "# c\nurl = v\ndisplay.thinking = collapsed\nprovider = llama.cpp\ndisplay.statistics = no\n"

# A provider change clears the key variable override; the same provider keeps it.
expect
	Config.with_settings("provider = llama.cpp\nurl = u\napi_key_env = MY_KEY\n", { provider: Provider.opencode_zen, url: "v", display: { statistics: True, thinking: Full } })
		.contains("api_key_env = \n") and Config.with_settings("provider = llama.cpp\nurl = u\napi_key_env = MY_KEY\n", { provider: Provider.opencode_zen, url: "v", display: { statistics: True, thinking: Full } }).contains("provider = opencode-zen\n")

expect
	Config.with_settings("provider = llama.cpp\nurl = u\napi_key_env = MY_KEY\n", { provider: Provider.llama_cpp, url: "v", display: { statistics: True, thinking: Full } })
		.contains("api_key_env = MY_KEY\n")

# `/provider` writes the provider, URL and model, and clears the key override on a change.
expect
	Config.with_provider("url = u\napi_key_env = MY_KEY\n", { provider: "opencode-zen", url: "https://opencode.ai/inference/openai/v1", model: "m" })
		== "url = https://opencode.ai/inference/openai/v1\napi_key_env = \nprovider = opencode-zen\nmodel = m\n"

expect
	Config.with_provider("provider = opencode-zen\nurl = u\nmodel = old\n", { provider: "opencode-zen", url: "v", model: "new" })
		== "provider = opencode-zen\nurl = v\nmodel = new\n"

# Provider and key variable

expect with_url("provider = opencode-zen").map_ok(|s| s.provider) == Ok(Provider.opencode_zen)

expect with_url("provider = opencode-go").map_ok(|s| s.provider) == Ok(Provider.opencode_go)

expect with_url("provider = nope") == Err(BadConfig(BadValue(2, "provider", ["llama.cpp", "opencode-zen", "opencode-go"])))

expect with_url("api_key_env = MY_KEY").map_ok(|s| s.api_key_env) == Ok(Ok("MY_KEY"))

expect with_url("api_key_env =").map_ok(|s| s.api_key_env) == Ok(Err(Unset))
