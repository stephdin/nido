## Command-line options for the Roc benchmark. Pure.
Args :: [].{

	## What `bench/main.roc` runs. `binary` empty means the default under `dist/`;
	## `model` empty means detect the loaded model from the server.
	Options : {
		binary : Str,
		url : Str,
		model : Str,
		only : List(Str),
		timeout_s : U64,
		startup_s : U64,
		approval : Str,
		keep : Bool,
		verbose : Bool,
		list : Bool,
	}

	## Parse arguments; an unknown flag or missing/invalid value is `BadArg`.
	parse : List(Str) -> Try(Options, [BadArg(Str)])
	parse = |args| parse_from(defaults, args)
}

parse_from : Args.Options, List(Str) -> Try(Args.Options, [BadArg(Str)])
parse_from = |options, args|
	match args {
		[] => Ok(options)
		["--list", .. as rest] => parse_from({ ..options, list: True }, rest)
		["--keep", .. as rest] => parse_from({ ..options, keep: True }, rest)
		["--verbose", .. as rest] => parse_from({ ..options, verbose: True }, rest)
		["--binary", binary, .. as rest] => parse_from({ ..options, binary }, rest)
		["--url", url, .. as rest] => parse_from({ ..options, url }, rest)
		["--model", model, .. as rest] => parse_from({ ..options, model }, rest)
		["--only", names, .. as rest] => parse_from({ ..options, only: csv(names) }, rest)
		["--timeout", value, .. as rest] =>
			match U64.from_str(value) {
				Ok(timeout_s) if timeout_s > 0 => parse_from({ ..options, timeout_s }, rest)
				_ => Err(BadArg(needs("--timeout")))
			}
		["--startup-timeout", value, .. as rest] =>
			match U64.from_str(value) {
				Ok(startup_s) if startup_s > 0 => parse_from({ ..options, startup_s }, rest)
				_ => Err(BadArg(needs("--startup-timeout")))
			}
		["--approval", approval, .. as rest] if ["y", "a", "n"].contains(approval) =>
			parse_from({ ..options, approval }, rest)
		[arg, ..] => Err(BadArg(needs(arg)))
	}

## What a flag with a missing or invalid value needs; an unknown one stays as it is.
needs : Str -> Str
needs = |arg|
	match arg {
		"--binary" => "--binary needs a path"
		"--url" => "--url needs a value"
		"--model" => "--model needs an id"
		"--only" => "--only needs task names"
		"--timeout" | "--startup-timeout" => "${arg} needs whole seconds"
		"--approval" => "--approval must be y, a or n"
		_ => arg
	}

defaults : Args.Options
defaults = {
	binary: "",
	url: "http://127.0.0.1:9931/v1",
	model: "",
	only: [],
	timeout_s: 240,
	startup_s: 60,
	approval: "y",
	keep: False,
	verbose: False,
	list: False,
}

csv : Str -> List(Str)
csv = |text|
	Str.split_on(text, ",")
		.map(|part| part.trim())
		.keep_if(|part| !part.is_empty())

# Tests

expect Args.parse([]) == Ok(defaults)

expect Args.parse(["--list"]) == Ok({ ..defaults, list: True })

expect Args.parse(["--only", "chat, read_file"]) == Ok({ ..defaults, only: ["chat", "read_file"] })

expect Args.parse(["--timeout", "30", "--approval", "a"]) == Ok({ ..defaults, timeout_s: 30, approval: "a" })

expect Args.parse(["--model", "m", "--url", "http://x/v1", "--keep", "--verbose"])
	== Ok({ ..defaults, model: "m", url: "http://x/v1", keep: True, verbose: True })

expect Args.parse(["--timeout", "0"]) == Err(BadArg("--timeout needs whole seconds"))

expect Args.parse(["--approval", "x"]) == Err(BadArg("--approval must be y, a or n"))

expect Args.parse(["--only"]) == Err(BadArg("--only needs task names"))

expect Args.parse(["nope"]) == Err(BadArg("nope"))
