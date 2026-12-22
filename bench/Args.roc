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
	parse = |args| {
		var $options = defaults
		var $error = Err(BadArg(""))
		var $ok = True
		var $i = 0.U64
		while $i < args.len() and $ok {
			arg = args.get($i) ?? ""
			if arg == "--list" {
				$options = { ..$options, list: True }
				$i = $i + 1
			} else if arg == "--keep" {
				$options = { ..$options, keep: True }
				$i = $i + 1
			} else if arg == "--verbose" {
				$options = { ..$options, verbose: True }
				$i = $i + 1
			} else if arg == "--binary" {
				match value_at(args, $i) {
					Ok(value) => {
						$options = { ..$options, binary: value }
						$i = $i + 2
					}
					Err(Missing) => {
						$error = Err(BadArg("--binary needs a path"))
						$ok = False
					}
				}
			} else if arg == "--url" {
				match value_at(args, $i) {
					Ok(value) => {
						$options = { ..$options, url: value }
						$i = $i + 2
					}
					Err(Missing) => {
						$error = Err(BadArg("--url needs a value"))
						$ok = False
					}
				}
			} else if arg == "--model" {
				match value_at(args, $i) {
					Ok(value) => {
						$options = { ..$options, model: value }
						$i = $i + 2
					}
					Err(Missing) => {
						$error = Err(BadArg("--model needs an id"))
						$ok = False
					}
				}
			} else if arg == "--only" {
				match value_at(args, $i) {
					Ok(value) => {
						$options = { ..$options, only: csv(value) }
						$i = $i + 2
					}
					Err(Missing) => {
						$error = Err(BadArg("--only needs task names"))
						$ok = False
					}
				}
			} else if arg == "--timeout" {
				match value_at(args, $i) {
					Ok(value) =>
						match U64.from_str(value) {
							Ok(seconds) if seconds > 0 => {
								$options = { ..$options, timeout_s: seconds }
								$i = $i + 2
							}
							_ => {
								$error = Err(BadArg("--timeout needs whole seconds"))
								$ok = False
							}
						}
					Err(Missing) => {
						$error = Err(BadArg("--timeout needs whole seconds"))
						$ok = False
					}
				}
			} else if arg == "--startup-timeout" {
				match value_at(args, $i) {
					Ok(value) =>
						match U64.from_str(value) {
							Ok(seconds) if seconds > 0 => {
								$options = { ..$options, startup_s: seconds }
								$i = $i + 2
							}
							_ => {
								$error = Err(BadArg("--startup-timeout needs whole seconds"))
								$ok = False
							}
						}
					Err(Missing) => {
						$error = Err(BadArg("--startup-timeout needs whole seconds"))
						$ok = False
					}
				}
			} else if arg == "--approval" {
				match value_at(args, $i) {
					Ok(value) if value == "y" or value == "a" or value == "n" => {
						$options = { ..$options, approval: value }
						$i = $i + 2
					}
					_ => {
						$error = Err(BadArg("--approval must be y, a or n"))
						$ok = False
					}
				}
			} else {
				$error = Err(BadArg(arg))
				$ok = False
			}
		}
		if $ok {
			Ok($options)
		} else {
			$error
		}
	}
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

value_at : List(Str), U64 -> Try(Str, [Missing])
value_at = |args, index|
	if index + 1 < args.len() {
		Ok(args.get(index + 1) ?? "")
	} else {
		Err(Missing)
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

expect Args.parse(["--timeout", "0"]).is_err()

expect Args.parse(["--approval", "x"]).is_err()

expect Args.parse(["--only"]).is_err()

expect Args.parse(["nope"]) == Err(BadArg("nope"))
