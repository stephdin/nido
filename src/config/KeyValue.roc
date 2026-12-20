## The line format of nido.conf: blank lines, `#` comments and `key = value` lines.
## Pure; `Config` gives the lines their meaning.
KeyValue :: [].{

	## A setting and its line number, counted from 1.
	Entry : {
		line : U64,
		key : Str,
		value : Str,
	}

	## What is wrong with a line, by its number.
	Error : [BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str)]

	## Only `keys` are allowed, each once. Values are raw text, trimmed.
	parse : Str, List(Str) -> Try(List(Entry), Error)
	parse = |text, keys| {
		var $entries = []
		var $line = 0
		for raw in Str.split_on(text, "\n") {
			$line = $line + 1
			match key_value(raw) {
				Ok({ key, value }) => {
					if !keys.contains(key) {
						return Err(UnknownKey($line, key))
					}
					if $entries.map(|e| e.key).contains(key) {
						return Err(DuplicateKey($line, key))
					}
					$entries = $entries.append({ line: $line, key, value })
				}
				Err(Skip) => {}
				Err(Bad) => {
					return Err(BadLine($line))
				}
			}
		}
		Ok($entries)
	}

	get : List(Entry), Str -> Try(Str, [Missing])
	get = |entries, key| find(entries, key).map_ok(|e| e.value)

	## The whole entry, for errors that need its line.
	find : List(Entry), Str -> Try(Entry, [Missing])
	find = |entries, key| entries.keep_if(|e| e.key == key).first().map_err(|_| Missing)

	## Replace the key's line, or append one. Comments, order and line endings stay.
	set : Str, Str, Str -> Str
	set = |text, key, value| {
		new_line = "${key} = ${value}"
		var $found = False
		var $lines = []
		for raw in Str.split_on(text, "\n") {
			is_key = match key_value(raw) {
				Ok(kv) => kv.key == key
				Err(_) => False
			}
			if is_key and !$found {
				$found = True
				$lines = $lines.append(if (raw.ends_with("\r")) "${new_line}\r" else new_line)
			} else {
				$lines = $lines.append(raw)
			}
		}

		if $found {
			Str.join_with($lines, "\n")
		} else if text.is_empty() or text.ends_with("\n") {
			"${text}${new_line}\n"
		} else {
			"${text}\n${new_line}\n"
		}
	}
}

## `Skip` for blank and comment lines. A key has no spaces; the value may contain `=`.
key_value : Str -> Try({ key : Str, value : Str }, [Skip, Bad])
key_value = |raw| {
	line = raw.trim()
	if line.is_empty() or line.starts_with("#") {
		return Err(Skip)
	}

	parts = Str.split_on(line, "=")
	key = (parts.first() ?? "").trim()
	if parts.len() < 2 or key.is_empty() or key.contains(" ") or key.contains("\t") {
		return Err(Bad)
	}

	Ok({ key, value: Str.join_with(parts.drop_first(1), "=").trim() })
}

# Tests

keys = ["url", "model"]

expect
	KeyValue.parse("# server\n\nurl = http://x/v1?a=b\r\n  model=q  \n", keys)
		== Ok([{ line: 3, key: "url", value: "http://x/v1?a=b" }, { line: 4, key: "model", value: "q" }])

expect KeyValue.parse("", keys) == Ok([])

expect KeyValue.parse("url = a\nmodel = \n", keys) == Ok([{ line: 1, key: "url", value: "a" }, { line: 2, key: "model", value: "" }])

expect KeyValue.parse("url = a\njust text\n", keys) == Err(BadLine(2))

expect KeyValue.parse("= a", keys) == Err(BadLine(1))

expect KeyValue.parse("my url = a", keys) == Err(BadLine(1))

expect KeyValue.parse("\nuri = a", keys) == Err(UnknownKey(2, "uri"))

expect KeyValue.parse("url = a\nurl = b", keys) == Err(DuplicateKey(2, "url"))

expect KeyValue.get([{ line: 1, key: "url", value: "a" }], "url") == Ok("a")

expect KeyValue.get([], "url") == Err(Missing)

expect KeyValue.find([{ line: 3, key: "url", value: "a" }], "url") == Ok({ line: 3, key: "url", value: "a" })

expect KeyValue.set("# c\nurl = a\nmodel = old\n", "model", "new") == "# c\nurl = a\nmodel = new\n"

expect KeyValue.set("url = a\r\nmodel = old\r\n", "model", "new") == "url = a\r\nmodel = new\r\n"

expect KeyValue.set("# model = x\nurl = a\n", "model", "q") == "# model = x\nurl = a\nmodel = q\n"

expect KeyValue.set("url = a", "model", "q") == "url = a\nmodel = q\n"

expect KeyValue.set("", "model", "q") == "model = q\n"
