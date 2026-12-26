## Server profiles: llama.cpp and the OpenCode presets, with pure helpers for
## their URLs, auth headers and destination. No I/O.
Provider :: [].{

	## How a provider expects its API key. `key_env` is the env var's default name.
	Auth : {
		mode : [None, Optional, Required],
		header : Str,
		prefix : Str,
	}

	## What the provider accepts beyond plain Chat Completions.
	Capabilities : {
		progress : Bool,
		stream_usage : Bool,
	}

	## Where the conversation id goes: a header, a top-level body field, or nowhere.
	SessionField : [None, Header(Str), Body(Str)]

	## A named server profile.
	Profile : {
		name : Str,
		label : Str,
		default_url : Str,
		kind : [LlamaCpp, OpenCode],
		auth : Auth,
		key_env : Try(Str, [None]),
		capabilities : Capabilities,
		loads : Bool,
		waits : Bool,
		session : SessionField,
	}

	## Where a change sends the conversation: the provider's label and URL host.
	Destination : { label : Str, host : Str }

	## The default provider.
	llama_cpp : Profile
	llama_cpp = {
		name: "llama.cpp",
		label: "llama.cpp",
		default_url: "http://127.0.0.1:9931/v1",
		kind: LlamaCpp,
		auth: { mode: Optional, header: "Authorization", prefix: "Bearer " },
		key_env: Err(None),
		capabilities: { progress: True, stream_usage: False },
		loads: True,
		waits: True,
		session: None,
	}

	## OpenCode Zen: one lane of OpenCode's gateway.
	opencode_zen : Profile
	opencode_zen = {
		name: "opencode-zen",
		label: "OpenCode Zen",
		default_url: "https://opencode.ai/inference/openai/v1",
		kind: OpenCode,
		auth: { mode: Required, header: "Authorization", prefix: "Bearer " },
		key_env: Ok("OPENCODE_API_KEY"),
		capabilities: { progress: False, stream_usage: False },
		loads: False,
		waits: False,
		session: Header("x-opencode-session"),
	}

	## OpenCode Go: the other lane, sharing Zen's key variable.
	opencode_go : Profile
	opencode_go = {
		name: "opencode-go",
		label: "OpenCode Go",
		default_url: "https://opencode.ai/inference/go/openai/v1",
		kind: OpenCode,
		auth: { mode: Required, header: "Authorization", prefix: "Bearer " },
		key_env: Ok("OPENCODE_API_KEY"),
		capabilities: { progress: False, stream_usage: False },
		loads: False,
		waits: False,
		session: Header("x-opencode-session"),
	}

	## The three presets, in the order `/provider` and `/setup` list them.
	all : List(Profile)
	all = [llama_cpp, opencode_zen, opencode_go]

	## The config words of the presets.
	names : List(Str)
	names = ["llama.cpp", "opencode-zen", "opencode-go"]

	## The preset for a config word; unknown words are `Unknown`.
	from_word : Str -> Try(Profile, [Unknown])
	from_word = |word|
		match word {
			"llama.cpp" => Ok(llama_cpp)
			"opencode-zen" => Ok(opencode_zen)
			"opencode-go" => Ok(opencode_go)
			_ => Err(Unknown)
		}

	## The model-list URL for a provider at `url`.
	models_url : Profile, Str -> Str
	models_url = |profile, url| {
		base = url.drop_suffix("/")
		match profile.kind {
			LlamaCpp => "${base}/models"
			OpenCode =>
				if base == "https://opencode.ai/inference/openai/v1" {
					"https://opencode.ai/inference/v1/models"
				} else if base == "https://opencode.ai/inference/go/openai/v1" {
					"https://opencode.ai/inference/go/v1/models"
				} else {
					"${base}/models"
				}
		}
	}

	## The env var holding the key: `api_key_env` overrides the provider's default.
	key_env_name : Profile, Try(Str, [Unset]) -> Try(Str, [None])
	key_env_name = |profile, override|
		match override {
			Ok(name) if !name.is_empty() => Ok(name)
			_ => profile.key_env
		}

	## `Needed` names the env var whose required key is missing from `env`;
	## `Settled`: the provider needs no key or has one. Optional keys never prompt.
	key_needed : Profile, Try(Str, [Unset]), List((Str, Str)) -> [Needed(Str), Settled]
	key_needed = |profile, override, env| {
		name =
			match key_env_name(profile, override) {
				Ok(env_name) => env_name
				Err(None) => return Settled
			}
		match profile.auth.mode {
			Required => if (env_value(env, name).is_empty()) Needed(name) else Settled
			_ => Settled
		}
	}

	## The auth headers for a provider from an env map. Optional keys missing
	## send none; required keys missing fail with the variable's name.
	auth_headers : Profile, Try(Str, [Unset]), List((Str, Str)) -> Try(List((Str, Str)), AuthErr)
	auth_headers = |profile, override, env| {
		key =
			match key_env_name(profile, override) {
				Ok(env_name) => {
					value = env_value(env, env_name)
					if value.is_empty() {
						Err(env_name)
					} else {
						Ok(value)
					}
				}
				Err(None) => Err("")
			}
		match profile.auth.mode {
			None => Ok([])
			Optional =>
				match key {
					Ok(secret) => Ok([(profile.auth.header, "${profile.auth.prefix}${secret}")])
					Err(_) => Ok([])
				}
			Required =>
				match key {
					Ok(secret) => Ok([(profile.auth.header, "${profile.auth.prefix}${secret}")])
					Err(env_name) => Err(MissingKey(env_name))
				}
		}
	}

	## The host of a URL, without the scheme or path.
	host : Str -> Str
	host = |url| {
		rest = url.drop_prefix("http://").drop_prefix("https://")
		Str.split_on(rest, "/").first() ?? rest
	}

	## The default in `nido.conf`: the provider profile, its URL and the key
	## variable override (`Unset` uses the provider's default variable). Not always
	## the endpoint in use: `/resume` can move away from it.
	Configured : {
		profile : Profile,
		url : Str,
		override : Try(Str, [Unset]),
	}

	## Where a provider would talk: the profile, the URL and its auth headers.
	Target : {
		profile : Profile,
		url : Str,
		headers : List((Str, Str)),
	}

	## The key variable override a switch to `profile` uses: the configured override
	## when it is the configured provider, else `Unset` (the presets' default variable).
	override_for : Configured, Profile -> Try(Str, [Unset])
	override_for = |configured, profile|
		if profile.name == configured.profile.name {
			configured.override
		} else {
			Err(Unset)
		}

	## Where `profile` would talk, given the configured default and the env. The
	## configured provider keeps its URL and key override; any other preset takes
	## its built-in URL and default variable. `Err(MissingKey)` names the env
	## variable of a required key that is not set.
	target : Configured, Profile, List((Str, Str)) -> Try(Target, AuthErr)
	target = |configured, profile, env| {
		headers = auth_headers(profile, override_for(configured, profile), env)?
		Ok({ profile, url: url_for(profile, configured.profile, configured.url), headers })
	}

	## The URL a provider talks to: the configured URL when it is the configured
	## provider, else the preset's built-in URL.
	url_for : Profile, Profile, Str -> Str
	url_for = |profile, configured, configured_url|
		if profile.name == configured.name {
			configured_url
		} else {
			profile.default_url
		}

	## A provider's label for a config word, or the word itself when unknown.
	label_of : Str -> Str
	label_of = |word|
		match from_word(word) {
			Ok(profile) => profile.label
			Err(Unknown) => word
		}

	## What a provider-change notice names as the destination.
	destination : Profile, Str -> Destination
	destination = |profile, url| { label: profile.label, host: host(url) }

	## What to try when the provider does not answer.
	unreachable_hint : Profile -> Str
	unreachable_hint = |profile|
		if profile.waits {
			"Start llama-server, or change url in nido.conf."
		} else {
			"Check url and api_key in nido.conf and .env."
		}
}

## Why `auth_headers` failed: the env variable that is not set.
AuthErr : [MissingKey(Str)]

## The last value for `name` in the env map, or `""`.
env_value : List((Str, Str)), Str -> Str
env_value = |env, name| {
	var $found = ""
	for (key, value) in env {
		if key == name {
			$found = value
		}
	}
	$found
}

# Tests

env_has = |name, value| [(name, value)]

expect Provider.from_word("llama.cpp") == Ok(Provider.llama_cpp)

expect Provider.from_word("opencode-zen") == Ok(Provider.opencode_zen)

expect Provider.from_word("opencode-go") == Ok(Provider.opencode_go)

expect Provider.from_word("nope") == Err(Unknown)

expect Provider.all.len() == 3

expect Provider.names == ["llama.cpp", "opencode-zen", "opencode-go"]

expect Provider.llama_cpp.loads and Provider.llama_cpp.waits and Provider.llama_cpp.capabilities.progress

expect !Provider.llama_cpp.capabilities.stream_usage and Provider.llama_cpp.session == None

expect !Provider.opencode_zen.loads and !Provider.opencode_zen.waits and !Provider.opencode_zen.capabilities.progress

expect Provider.opencode_zen.session == Header("x-opencode-session")

expect Provider.opencode_go.session == Header("x-opencode-session")

expect Provider.opencode_zen.key_env == Ok("OPENCODE_API_KEY") and Provider.opencode_go.key_env == Ok("OPENCODE_API_KEY")

# URLs

expect Provider.models_url(Provider.llama_cpp, "http://127.0.0.1:9931/v1") == "http://127.0.0.1:9931/v1/models"

expect Provider.models_url(Provider.opencode_zen, "https://opencode.ai/inference/openai/v1") == "https://opencode.ai/inference/v1/models"

expect Provider.models_url(Provider.opencode_go, "https://opencode.ai/inference/go/openai/v1") == "https://opencode.ai/inference/go/v1/models"

expect Provider.models_url(Provider.opencode_zen, "https://opencode.ai/zen/v1") == "https://opencode.ai/zen/v1/models"

expect Provider.models_url(Provider.opencode_go, "https://opencode.ai/zen/go/v1") == "https://opencode.ai/zen/go/v1/models"

expect Provider.models_url(Provider.opencode_zen, "https://proxy.example/v1") == "https://proxy.example/v1/models"

# Auth headers

expect Provider.key_env_name(Provider.opencode_zen, Err(Unset)) == Ok("OPENCODE_API_KEY")

expect Provider.key_env_name(Provider.opencode_zen, Ok("CUSTOM_KEY")) == Ok("CUSTOM_KEY")

expect Provider.key_env_name(Provider.llama_cpp, Err(Unset)) == Err(None)

no_auth = {
	..Provider.llama_cpp,
	auth: { mode: None, header: "Authorization", prefix: "Bearer " },
}

expect Provider.auth_headers(no_auth, Err(Unset), env_has("LLAMA_KEY", "secret")) == Ok([])

expect Provider.auth_headers(Provider.llama_cpp, Err(Unset), []) == Ok([])

expect Provider.auth_headers(Provider.llama_cpp, Ok("LLAMA_KEY"), env_has("LLAMA_KEY", "secret")) == Ok([("Authorization", "Bearer secret")])

expect Provider.auth_headers(Provider.llama_cpp, Ok("LLAMA_KEY"), []) == Ok([])

expect Provider.key_needed(Provider.opencode_zen, Err(Unset), []) == Needed("OPENCODE_API_KEY")

expect Provider.key_needed(Provider.opencode_zen, Err(Unset), env_has("OPENCODE_API_KEY", "sk-1")) == Settled

expect Provider.key_needed(Provider.opencode_go, Ok("CUSTOM_KEY"), []) == Needed("CUSTOM_KEY")

expect Provider.key_needed(Provider.llama_cpp, Ok("LLAMA_KEY"), []) == Settled

expect Provider.auth_headers(Provider.opencode_zen, Err(Unset), []) == Err(MissingKey("OPENCODE_API_KEY"))

expect Provider.auth_headers(Provider.opencode_zen, Err(Unset), env_has("OPENCODE_API_KEY", "sk-1")) == Ok([("Authorization", "Bearer sk-1")])

expect Provider.auth_headers(Provider.opencode_go, Err(Unset), env_has("OPENCODE_API_KEY", "sk-1")) == Ok([("Authorization", "Bearer sk-1")])

expect Provider.auth_headers(Provider.opencode_zen, Ok("CUSTOM_KEY"), env_has("CUSTOM_KEY", "sk-2")) == Ok([("Authorization", "Bearer sk-2")])

# Destination and hints

expect Provider.host("https://example.org") == "example.org"

expect Provider.host("127.0.0.1:9931/v1") == "127.0.0.1:9931"

expect Provider.destination(Provider.opencode_zen, "https://opencode.ai/inference/openai/v1") == { label: "OpenCode Zen", host: "opencode.ai" }

expect Provider.destination(Provider.llama_cpp, "http://127.0.0.1:9931/v1") == { label: "llama.cpp", host: "127.0.0.1:9931" }

expect Provider.unreachable_hint(Provider.llama_cpp) == "Start llama-server, or change url in nido.conf."

expect Provider.unreachable_hint(Provider.opencode_go) == "Check url and api_key in nido.conf and .env."

# A URL for a switch: the configured URL stays only for the configured provider.

expect Provider.url_for(Provider.opencode_zen, Provider.llama_cpp, "http://127.0.0.1:9931/v1") == "https://opencode.ai/inference/openai/v1"

expect Provider.url_for(Provider.opencode_go, Provider.llama_cpp, "http://127.0.0.1:9931/v1") == "https://opencode.ai/inference/go/openai/v1"

expect Provider.url_for(Provider.llama_cpp, Provider.llama_cpp, "http://192.168.2.153:9931/v1") == "http://192.168.2.153:9931/v1"

expect Provider.url_for(Provider.opencode_zen, Provider.opencode_zen, "https://proxy.example/v1") == "https://proxy.example/v1"

# A target: the configured provider keeps its URL and key variable, another preset
# takes its own, and a required key must be set.
proxied : Provider.Configured
proxied = {
	profile: Provider.opencode_zen,
	url: "https://proxy.example/v1",
	override: Ok("CUSTOM_KEY"),
}

both_keys : List((Str, Str))
both_keys = [("CUSTOM_KEY", "sk-1"), ("OPENCODE_API_KEY", "sk-2")]

expect Provider.target(proxied, Provider.opencode_zen, both_keys) == Ok({ profile: Provider.opencode_zen, url: "https://proxy.example/v1", headers: [("Authorization", "Bearer sk-1")] })

expect Provider.target(proxied, Provider.opencode_go, both_keys) == Ok({ profile: Provider.opencode_go, url: Provider.opencode_go.default_url, headers: [("Authorization", "Bearer sk-2")] })

expect Provider.target(proxied, Provider.llama_cpp, []) == Ok({ profile: Provider.llama_cpp, url: Provider.llama_cpp.default_url, headers: [] })

expect Provider.target(proxied, Provider.opencode_zen, []) == Err(MissingKey("CUSTOM_KEY"))

expect Provider.target(proxied, Provider.opencode_go, []) == Err(MissingKey("OPENCODE_API_KEY"))

expect Provider.label_of("opencode-go") == "OpenCode Go"

expect Provider.label_of("gone") == "gone"
