## The name/value map from the process environment and `.env`. Pure: `EnvFile`
## reads the files and implements `Save`.
Env :: [].{

	## Variable names and values, each name once (last value wins).
	Map : List((Str, Str))

	## What is wrong with a line in `.env`, by its number.
	Error : [BadLine(U64)]

	## Writes one variable to `.env` and returns the map with it set.
	Save : {
		set! : Str, Str => Try(Map, [EnvSaveFailed(Str)]),
	}

	## `.env` as a map; blank lines and `#` comments are skipped, duplicates
	## take the last value, and surrounding single or double quotes are stripped.
	parse : Str -> Try(Map, [BadEnv(Error)])
	parse = |text| {
		var $vars = []
		var $line = 0
		for raw in Str.split_on(text, "\n") {
			$line = $line + 1
			match entry(raw) {
				Ok({ key, value }) => {
					$vars = put($vars, key, value)
				}
				Err(Skip) => {}
				Err(Bad) => return Err(BadEnv(BadLine($line)))
			}
		}
		Ok($vars)
	}

	## The value of `name`, or `Missing`.
	lookup : Map, Str -> Try(Str, [Missing])
	lookup = |vars, name|
		vars.keep_if(|(key, _)| key == name).first().map_ok(|(_, value)| value).map_err(|_| Missing)

	## The map with `name` set to `value`, replacing its entry if present.
	put : Map, Str, Str -> Map
	put = |vars, name, value| {
		var $found = False
		var $next = []
		for (key, old) in vars {
			if key == name and !$found {
				$found = True
				$next = $next.append((name, value))
			} else {
				$next = $next.append((key, old))
			}
		}
		if $found {
			$next
		} else {
			$next.append((name, value))
		}
	}

	## The first map with the pairs applied over it (process env overrides `.env`).
	with_process : Map, List((Str, Str)) -> Map
	with_process = |vars, pairs|
		List.fold(pairs, vars, |acc, (name, value)| put(acc, name, value))

	## `.env` text with `name` replaced on its last line or appended as `name=value`,
	## preserving comments, order and line endings.
	set : Str, Str, Str -> Str
	set = |text, name, value| {
		var $lines = []
		var $index = 0.U64
		var $found = Err(Missing)
		for raw in Str.split_on(text, "\n") {
			$lines = $lines.append(raw)
			match entry(raw) {
				Ok(pair) if pair.key == name => {
					$found = Ok($index)
				}
				_ => {}
			}
			$index = $index + 1
		}
		new_line = "${name}=${quote_value(value)}"
		match $found {
			Ok(target) => {
				var $out = []
				var $i = 0.U64
				for raw in $lines {
					if $i == target {
						$out = $out.append(if (raw.ends_with("\r")) "${new_line}\r" else new_line)
					} else {
						$out = $out.append(raw)
					}
					$i = $i + 1
				}
				Str.join_with($out, "\n")
			}
			Err(Missing) => {
				ending = if text.ends_with("\r\n") {
					"\r"
				} else {
					""
				}
				if text.is_empty() or text.ends_with("\n") {
					"${text}${new_line}${ending}\n"
				} else {
					"${text}\n${new_line}${ending}\n"
				}
			}
		}
	}
}

## One `.env` line: `Skip` for blanks and comments, `Bad` when it isn't `KEY=value`.
entry : Str -> Try({ key : Str, value : Str }, [Skip, Bad])
entry = |raw| {
	line = raw.trim()
	if line.is_empty() or line.starts_with("#") {
		return Err(Skip)
	}
	body =
		if line.starts_with("export ") {
			line.drop_prefix("export ").trim_start()
		} else {
			line
		}
	parts = Str.split_on(body, "=")
	key = (parts.first() ?? "").trim()
	if parts.len() < 2 or key.is_empty() or key.contains(" ") or key.contains("\t") {
		return Err(Bad)
	}
	value = Str.join_with(parts.drop_first(1), "=").trim()
	Ok({ key, value: unquote(value) })
}

## A value wrapped in matching quotes keeps what is inside them.
unquote : Str -> Str
unquote = |raw|
	if raw.count_utf8_bytes() >= 2 and raw.starts_with("\"") and raw.ends_with("\"") {
		raw.drop_prefix("\"").drop_suffix("\"")
	} else if raw.count_utf8_bytes() >= 2 and raw.starts_with("'") and raw.ends_with("'") {
		raw.drop_prefix("'").drop_suffix("'")
	} else {
		raw
	}

quote_value : Str -> Str
quote_value = |value|
	if needs_quotes(value) {
		"\"${value}\""
	} else {
		value
	}

needs_quotes : Str -> Bool
needs_quotes = |value|
	value != value.trim()
		or value.contains(" ")
		or value.contains("\t")
		or value.contains("#")
		or value.contains("\"")
		or value.contains("'")
		or value.contains("\r")
		or value.contains("\n")

# Tests

expect Env.parse("") == Ok([])

expect
	Env.parse("# comment\n\nexport A=1\n  B = \"two words\"  \nC='three'\nD=a=b\n")
		== Ok([("A", "1"), ("B", "two words"), ("C", "three"), ("D", "a=b")])

expect Env.parse("A=1\r\nB=2\r\n") == Ok([("A", "1"), ("B", "2")])

expect Env.parse("A=1\nA=2\nB=3\n") == Ok([("A", "2"), ("B", "3")])

expect Env.parse("A=\n") == Ok([("A", "")])

expect Env.parse("not a line\n") == Err(BadEnv(BadLine(1)))

expect Env.parse("A=1\n=bad\n") == Err(BadEnv(BadLine(2)))

expect Env.parse("A=1\nexport \n") == Err(BadEnv(BadLine(2)))

expect Env.lookup([("A", "1"), ("B", "2")], "B") == Ok("2")

expect Env.lookup([("A", "1")], "B") == Err(Missing)

expect Env.put([("A", "1"), ("B", "2")], "A", "9") == [("A", "9"), ("B", "2")]

expect Env.put([("A", "1")], "B", "2") == [("A", "1"), ("B", "2")]

expect Env.with_process([("A", "dotenv"), ("B", "dotenv")], [("B", "process"), ("C", "process")]) == [("A", "dotenv"), ("B", "process"), ("C", "process")]

expect Env.set("# c\nA=1\nB=2\n", "B", "x") == "# c\nA=1\nB=x\n"

expect Env.set("A=1\r\nB=2\r\n", "A", "x") == "A=x\r\nB=2\r\n"

expect Env.set("A=1\r\n", "B", "x") == "A=1\r\nB=x\r\n"

expect Env.set("# c\nA=1\n", "B", "x") == "# c\nA=1\nB=x\n"

expect Env.set("A=1", "B", "x") == "A=1\nB=x\n"

expect Env.set("", "B", "x") == "B=x\n"

expect Env.set("A=1\nA=2\n", "A", "x") == "A=1\nA=x\n"

# Quoting round-trips through parse.
expect Env.set("", "A", "two words") == "A=\"two words\"\n"

expect Env.set("", "A", "a\"b") == "A=\"a\"b\"\n"

expect Env.parse(Env.set("", "A", "two words")) == Ok([("A", "two words")])

expect Env.parse(Env.set("", "A", "a\"b")) == Ok([("A", "a\"b")])

expect Env.parse(Env.set("", "A", "#tag")) == Ok([("A", "#tag")])
