## What every tool is and shares: its shape, what the user may allow, and
## the path argument of the file tools with the rule for allowed paths.
Tool :: [].{

	## A tool as nido offers it. `purpose` and the verbs are for the user:
	## `▸ read a.roc` before it runs, `▸ reading a.roc` while it runs unasked.
	## `default` is its permission when `nido.conf` doesn't set one.
	Spec : {
		name : Str,
		purpose : Str,
		verb : Str,
		doing : Str,
		default : Permission,
		definition : Str,
	}

	## Run it unasked, ask first, or not at all.
	Permission : [Allow, Ask, Deny]

	## A description for the model, written one rule per sentence.
	sentences : List(Str) -> Str
	sentences = |rules| Str.join_with(rules, " ")

	## A text parameter.
	string : Str -> { type : Str, description : Str }
	string = |description| { type: "string", description }

	## A yes-or-no parameter.
	boolean : Str -> { type : Str, description : Str }
	boolean = |description| { type: "boolean", description }

	## A whole-number parameter.
	integer : Str -> { type : Str, description : Str }
	integer = |description| { type: "integer", description }

	## The path parameter of the file tools.
	file_path : { type : Str, description : Str }
	file_path = string("File path relative to the project root.")

	## A JSON field that may be missing or `null`.
	Optional(a) : Try(Try(a, [Null]), [Missing])

	## A JSON number or a numeric string, as small models may quote numbers.
	IntArg := I64.{
		is_eq : _
		parser_for : encoding -> (state -> ArgParsed(IntArg, state))
			where [
				encoding.parse_i64 : encoding, state -> ArgParsed(I64, state),
				encoding.parse_str : encoding, state -> ArgParsed(Str, state),
			]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				match encoding.parse_i64(state) {
					Ok(parsed) => Ok({ value: IntArg.(parsed.value), rest: parsed.rest })
					Err(_) => {
						parsed =
							encoding.parse_str(state) ? |InvalidJson(message)| InvalidJson(message)
						number =
							match I64.from_str(parsed.value.trim()) {
								Ok(value) => Ok(value)
								Err(_) => Err(InvalidJson("Numbers are whole numbers, like 12."))
							}
						Ok({ value: IntArg.(number?), rest: parsed.rest })
					}
				}
			}
		}
	}

	## The number in an `IntArg`.
	int_arg : IntArg -> I64
	int_arg = |IntArg.(n)| n

	## An optional integer argument: missing or `null` is `Err(Unset)`.
	optional_int : Optional(IntArg) -> Try(I64, [Unset])
	optional_int = |field|
		match field {
			Ok(Ok(arg)) => Ok(int_arg(arg))
			_ => Err(Unset)
		}

	## `1 line`, `12 lines`: for notes and results.
	lines : U64 -> Str
	lines = |n| if (n == 1) "1 line" else "${n.to_str()} lines"

	## Byte-order comparison of two texts, for sorting.
	compare : Str, Str -> [Before, Same, After]
	compare = |a, b| {
		left = a.to_utf8()
		right = b.to_utf8()
		limit = if (left.len() < right.len()) left.len() else right.len()
		var $i = 0.U64
		var $result = Same
		var $done = False
		while $i < limit and !$done {
			left_byte = left.get($i) ?? 0
			right_byte = right.get($i) ?? 0
			if left_byte < right_byte {
				$result = Before
				$done = True
			} else if left_byte > right_byte {
				$result = After
				$done = True
			}
			$i = $i + 1
		}
		if $done {
			$result
		} else if left.len() < right.len() {
			Before
		} else if left.len() > right.len() {
			After
		} else {
			Same
		}
	}

	## At most `max` bytes, cut at a character; `…` means it was cut.
	shorten : Str, U64 -> Str
	shorten = |text, max|
		if text.count_utf8_bytes() <= max {
			text
		} else {
			"${Str.from_utf8_lossy(text.to_utf8().take_first(max)).drop_suffix("\u(fffd)")}…"
		}

	## Unicode characters, counting UTF-8 leading bytes, not continuation bytes.
	char_count : Str -> U64
	char_count = |text| {
		var $count = 0.U64
		for byte in text.to_utf8() {
			if byte < 0x80 or byte >= 0xC0 {
				$count = $count + 1
			}
		}
		$count
	}

	## At most `max` Unicode characters, never splitting one.
	take_chars : Str, U64 -> Str
	take_chars = |text, max| {
		var $seen = 0.U64
		var $bytes = 0.U64
		var $done = False
		for byte in text.to_utf8() {
			if !$done and (byte < 0x80 or byte >= 0xC0) {
				if $seen == max {
					$done = True
				} else {
					$seen = $seen + 1
					$bytes = $bytes + 1
				}
			} else if !$done and $seen > 0 {
				$bytes = $bytes + 1
			}
		}
		Str.from_utf8_lossy(text.to_utf8().take_first($bytes))
	}

	## The path in a tool call's arguments.
	path_in : Str -> Try(Str, [InvalidJson(Str)])
	path_in = |arguments| {
		args : PathArgs
		args = Json.parse(arguments)?
		Ok(args.path)
	}

	## The pattern in a search tool's arguments.
	pattern_in : Str -> Try(Str, [InvalidJson(Str)])
	pattern_in = |arguments| {
		args : PatternArgs
		args = Json.parse(arguments)?
		Ok(args.pattern)
	}

	## The from/to paths in a move call's arguments.
	move_in : Str -> Try({ from : Str, to : Str }, [InvalidJson(Str)])
	move_in = |arguments| {
		args : MoveArgs
		args = Json.parse(arguments)?
		Ok({ from: args.from, to: args.to })
	}

	## Only paths inside the project: no absolute paths, drive letters, `~` or `..`.
	## Paths come back with `/`; `Err` holds the message for the model.
	check_path : Str -> Try(Str, Str)
	check_path = |path| {
		trimmed = path.trim()
		if trimmed.is_empty() {
			return Err("The path is empty. Give a file path like src/main.roc.")
		}

		normalized = Str.replace_each(trimmed, "\\", "/")
		segments = Str.split_on(normalized, "/")
		rooted = trimmed.starts_with("/") or trimmed.starts_with("\\") or trimmed.starts_with("~")
		absolute = rooted or trimmed.contains(":")
		if absolute or segments.contains("..") {
			return Err(
				"Path not allowed: ${trimmed}. Use a path inside the project, like src/main.roc.",
			)
		}
		parts =
			segments
				.keep_if(|segment| segment != "" and segment != ".")
				.map(|segment| segment.with_ascii_lowercased())
		if parts == [".env"] {
			return Err("Path not allowed: .env is nido's own environment.")
		}

		Ok(normalized)
	}

	## Like `check_path`, for tools that change files: also nothing inside `.git`
	## and not `nido.conf`, so the model can't change its own configuration.
	check_writable : Str -> Try(Str, Str)
	check_writable = |path| {
		checked = check_path(path)?
		segments =
			Str.split_on(checked, "/")
				.keep_if(|s| s != "" and s != ".")
				.map(|s| s.with_ascii_lowercased())
		if segments.is_empty() {
			return Err("Path not allowed: ${checked}. Use a path inside the project.")
		}
		if segments.first() == Ok(".git") {
			return Err("Path not allowed: ${checked}. Files inside .git are off-limits.")
		}
		if segments == ["nido.conf"] {
			return Err("Path not allowed: nido.conf is nido's own configuration.")
		}
		is_sessions =
			segments == ["sessions.db"]
				or segments == ["sessions.db-wal"]
				or segments == ["sessions.db-shm"]
		if is_sessions {
			return Err("Path not allowed: ${checked} is nido's session database.")
		}
		Ok(checked)
	}
}

## What a format's parser returns for one value.
ArgParsed(a, state) : Try({ value : a, rest : state }, [InvalidJson(Str)])

## The `{"path": ...}` argument of the file tools; a missing path decodes as "".
PathArgs := { path : Str ?? "" }.{
	is_eq : _
	parser_for : _
}

## The `{"pattern": ...}` argument of the search tools; a missing pattern decodes as "".
PatternArgs := { pattern : Str ?? "" }.{
	is_eq : _
	parser_for : _
}

## The `{"from": ..., "to": ...}` arguments of `move_path`; missing ones decode as "".
MoveArgs := { from : Str ?? "", to : Str ?? "" }.{
	is_eq : _
	parser_for : _
}

# Tests

expect Tool.path_in("{\"path\":\"src\"}") == Ok("src")

expect Tool.path_in("{\"file\":\"a.roc\"}") == Ok("")

expect Tool.path_in("not json").is_err()

expect Tool.pattern_in("{\"pattern\":\"foo\"}") == Ok("foo")

expect Tool.move_in("{\"from\":\"a\",\"to\":\"b\"}") == Ok({ from: "a", to: "b" })

expect Tool.move_in("not json").is_err()

expect Tool.compare("a", "b") == Before

expect Tool.compare("b", "a") == After

expect Tool.compare("a", "a") == Same

expect Tool.compare("a", "aa") == Before

expect Tool.check_path(" src\\cli\\View.roc ") == Ok("src/cli/View.roc")

expect Tool.integer("How many.") == { type: "integer", description: "How many." }

parse_int_args : Str -> Try({ n : Optional(IntArg) }, [InvalidJson(Str)])
parse_int_args = |json| Json.parse(json)

expect parse_int_args("{\"n\":5}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Ok(5))

expect parse_int_args("{\"n\":\"5\"}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Ok(5))

expect parse_int_args("{\"n\":null}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Err(Unset))

expect parse_int_args("{}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Err(Unset))

expect Tool.shorten("abcdef", 3) == "abc…"

expect Tool.shorten("abc", 3) == "abc"

# A cut inside a multi-byte character drops the whole character.
expect Tool.shorten("üü", 3) == "ü…"

expect Tool.char_count("aé😀") == 3

expect Tool.take_chars("aé😀", 2) == "aé"

expect Tool.check_path("../secret.txt") == Err("Path not allowed: ../secret.txt. Use a path inside the project, like src/main.roc.")

expect Tool.check_path("src\\..\\..\\x").is_err()

expect Tool.check_path("/etc/passwd").is_err()

expect Tool.check_path("~/x").is_err()

expect Tool.check_path("C:/Windows/win.ini").is_err()

expect Tool.check_path("") == Err("The path is empty. Give a file path like src/main.roc.")

expect Tool.check_writable("src/a.roc") == Ok("src/a.roc")

expect Tool.check_writable(".").is_err()

expect Tool.check_writable("./").is_err()

expect Tool.check_writable("./.").is_err()

expect Tool.check_writable("../a.roc").is_err()

expect Tool.check_writable(".git/config") == Err("Path not allowed: .git/config. Files inside .git are off-limits.")

expect Tool.check_writable("./.GIT\\hooks\\pre-commit").is_err()

expect Tool.check_writable("nido.conf") == Err("Path not allowed: nido.conf is nido's own configuration.")

expect Tool.check_writable("./Nido.conf").is_err()

# Only the one in the project root is nido's.
expect Tool.check_writable("docs/nido.conf") == Ok("docs/nido.conf")

expect Tool.check_writable("sessions.db") == Err("Path not allowed: sessions.db is nido's session database.")

expect Tool.check_writable("./Sessions.db-wal").is_err()

expect Tool.check_writable("docs/sessions.db") == Ok("docs/sessions.db")

expect Tool.check_writable(".gitignore") == Ok(".gitignore")

# The root `.env` is off-limits to reads and writes; a nested one is not the root file.
expect Tool.check_path(".env") == Err("Path not allowed: .env is nido's own environment.")

expect Tool.check_path("./.ENV") == Err("Path not allowed: .env is nido's own environment.")

expect Tool.check_writable(".env") == Err("Path not allowed: .env is nido's own environment.")

expect Tool.check_path("docs/.env") == Ok("docs/.env")
