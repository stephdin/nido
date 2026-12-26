import ./Ansi
import ../../llm/Provider

## What nido says when something fails: all of it goes to stderr. Pure.
ErrorView :: [].{

	error = |err|
		match err {
			ConfigUnreadable(msg) => "Could not read nido.conf: ${msg}"
			BadConfig(BadLine(line)) =>
				"${at_line(line)}: write key = value, or start a comment with #."
			BadConfig(UnknownKey(line, key)) => "${at_line(line)}: unknown setting ${key}."
			BadConfig(DuplicateKey(line, key)) => "${at_line(line)}: ${key} is set twice."
			BadConfig(MissingKey(key)) => "nido.conf: ${key} is missing."
			BadConfig(BadValue(line, key, words)) => "${at_line(line)}: ${key} is ${either(words)}."
			BadConfig(EmptyValue(line, key)) => "${at_line(line)}: ${key} cannot be empty."
			EnvUnreadable(msg) => "Could not read .env: ${msg}"
			BadEnv(BadLine(line)) =>
				"${env_at_line(line)}: write KEY=value, or start a comment with #."
			MissingKey(name) => "${name} is not set. Add it to .env or the environment."
			Unreachable(url) => "No server at ${url}."
			Interrupted => "Interrupted."
			NoModels(url) => "The server at ${url} lists no models."
			LoadFailed(name) => "Could not load ${name}. The llama-server log says why."
			SaveFailed(msg) => "Could not save nido.conf: ${msg}"
			EnvSaveFailed(msg) => "Could not save .env: ${msg}"
			TransportErr(msg) => msg
			BadStatus(code, body) => "The server answered ${status_code(code)}: ${body}"
			InvalidJson(msg) => "Could not decode the server's answer: ${msg}"
			Broken(_, Failed(msg)) => msg
			Broken(_, InvalidJson(msg)) => "Could not decode the server's answer: ${msg}"
			Broken(_, BadUtf8) => "The server's answer is not valid UTF-8."
			Broken(_, ServerErr(msg)) => "The server reported an error: ${msg}"
		}

	## Like `error`, but an unreachable URL names the provider's hint.
	error_for = |provider, err|
		match err {
			Unreachable(url) => extra_unreachable(provider, url)
			_ => error(err)
		}

	## No answer from the server, as an error and above the waiting line.
	no_server : Provider.Profile, Str -> Str
	no_server = |provider, url|
		if provider.waits {
			"No llama.cpp server at ${url}."
		} else {
			"No server at ${url}."
		}

	## A resumed session whose saved provider no preset names any more.
	saved_provider : Str -> Str
	saved_provider = |word|
		"This session was saved on ${word}, which is not a known provider. Use /provider to switch."

	## A resumed session whose provider no longer lists its model.
	model_gone : Str -> Str
	model_gone = |name|
		"The server no longer lists ${name}. Use /model to pick another."

	## `/new` when the configured default cannot be reached: the active endpoint stays.
	configured_unreachable : Str
	configured_unreachable =
		Ansi.dim("Could not reach the configured provider. Still using the current one.")

	## Start-up warning when `sessions.db` cannot be used.
	sessions_off : Str -> Str
	sessions_off = |reason| Ansi.dim("Sessions are off: ${reason}")

	sessions_save_failed : Str -> Str
	sessions_save_failed = |reason| Ansi.dim("Sessions could not be saved: ${reason}")

	sessions_read_failed : Str -> Str
	sessions_read_failed = |reason| Ansi.dim("Sessions could not be read: ${reason}")
}

extra_unreachable = |provider, url| {
	found = ErrorView.no_server(provider, url)
	if (provider.waits) found else "${found}\n${Provider.unreachable_hint(provider)}"
}

## `yes or no`.
either : List(Str) -> Str
either = |words| Str.join_with(words, " or ")

## `ErrorView.error` is unannotated, so methods on its payloads need annotated helpers.
status_code : U16 -> Str
status_code = |code| code.to_str()

at_line : U64 -> Str
at_line = |line| "nido.conf, line ${line.to_str()}"

env_at_line : U64 -> Str
env_at_line = |line| ".env, line ${line.to_str()}"

# Tests

expect ErrorView.error(EnvSaveFailed("denied")) == "Could not save .env: denied"

expect ErrorView.error(BadConfig(BadValue(3, "statistics", ["yes", "no"]))) == "nido.conf, line 3: statistics is yes or no."

expect ErrorView.error(BadConfig(EmptyValue(4, "url"))) == "nido.conf, line 4: url cannot be empty."

expect ErrorView.error(Broken({ content: "", reasoning: "", tool_calls: [] }, ServerErr("boom"))) == "The server reported an error: boom"

expect ErrorView.error(BadStatus(404.U16, "gone")) == "The server answered 404: gone"

expect ErrorView.error_for(Provider.llama_cpp, Unreachable("http://x/v1")) == "No llama.cpp server at http://x/v1."

expect ErrorView.error_for(Provider.opencode_zen, Unreachable("https://x/v1")) == "No server at https://x/v1.\nCheck url and api_key in nido.conf and .env."

expect ErrorView.sessions_off("locked") == Ansi.dim("Sessions are off: locked")
