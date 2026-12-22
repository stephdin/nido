import ../Tool

## The `read_file` tool: its entry in `Tools.all`, the argument check,
## the line range as text for the model and the note for the user.
ReadFile :: [].{

	## What `Tools.Files.read_file!` returns.
	Outcome : Try(Str, [NotFound, IsADirectory, Other(Str)])

	## A checked read: the file, the 1-based first line, and the last line
	## if one was given.
	Read : {
		path : Str,
		start_line : U64,
		end_line : Try(U64, [Unset]),
	}

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "read files",
		verb: "read",
		doing: "reading",
		default: Allow,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Read a text file from the project.",
					"Use a path relative to the project root, like src/main.roc.",
					"start_line and end_line select lines, 1-based and inclusive.",
					"Output is unnumbered, at most 300 lines per call; continue with start_line.",
					"A line over 2000 characters ends with ... (line truncated to 2000 chars).",
					"That marker is not file text; use run_command for the full line.",
				]),
				parameters: {
					type: "object",
					properties: {
						path: Tool.file_path,
						start_line: Tool.integer("First line to read, 1-based. Defaults to 1."),
						end_line: Tool.integer("Last line to read, inclusive. Defaults to end."),
					},
					required: ["path"],
				},
			},
		}),
	}

	## The file and line range to read, or the message for the model.
	parse : Str -> Try(Read, Str)
	parse = |arguments| {
		invalid = "Invalid arguments for read_file. Send {\"path\": \"<file>\"}."
		args : {
			path : Try(Str, [Missing]),
			start_line : Optional(Bound),
			end_line : Optional(Bound),
		}
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid)
			}
		raw_path =
			match args.path {
				Ok(path) => path
				Err(Missing) => ""
			}
		path = Tool.check_path(raw_path)?
		start_line =
			match line_number(args.start_line) {
				Ok(n) if n > 0 => n.to_u64_try() ?? 1
				_ => 1
			}
		end_line =
			match line_number(args.end_line) {
				Ok(n) if n > 0 => {
					last = n.to_u64_try() ?? start_line
					if last < start_line {
						Ok(start_line)
					} else {
						Ok(last)
					}
				}
				Ok(_) => Ok(start_line)
				Err(Unset) => Err(Unset)
			}
		Ok({ path, start_line, end_line })
	}

	## The text the model gets back: the lines asked for, cut to a page.
	result : Read, Outcome -> Str
	result = |read, outcome|
		match outcome {
			Ok(text) => {
				lines = lines_of(text)
				total = lines.len()
				if text.trim().is_empty() and read.start_line == 1 {
					return "The file ${read.path} is empty."
				}
				if read.start_line > total {
					return past_end(read.path, total, read.start_line)
				}

				page = page_of(lines, read.start_line, end_of(read, total))
				if page.cut {
					footer = cut_note(page, total)
					separator = if (page.text.ends_with("\n")) "" else "\n"
					"${page.text}${separator}${footer}"
				} else {
					page.text
				}
			}
			Err(NotFound) => "File not found: ${read.path}."
			Err(IsADirectory) =>
				"${read.path} is a directory, not a file. Use list_dir to see what is in it."
			Err(Other(message)) => "Could not read ${read.path}: ${message}."
		}

	## A few words for the user about how it went, like `42 lines` or
	## `lines 301–600 of 1240` when the page was cut.
	note : Read, Outcome -> Str
	note = |read, outcome|
		match outcome {
			Ok(text) => {
				lines = lines_of(text)
				total = lines.len()
				if text.trim().is_empty() and read.start_line == 1 {
					return "empty"
				}
				if read.start_line > total {
					return "past the end"
				}

				page = page_of(lines, read.start_line, end_of(read, total))
				if page.cut {
					"lines ${page.first.to_str()}–${page.last.to_str()} of ${total.to_str()}"
				} else {
					Tool.lines(page.count)
				}
			}
			Err(NotFound) => "not found"
			Err(IsADirectory) => "a directory"
			Err(Other(message)) => "could not read: ${message}"
		}
}

name : Str
name = "read_file"

## One call returns at most this many lines, letting small models page a file.
max_lines : U64
max_lines = 300

## Longer lines are cut at this many Unicode characters, not bytes.
max_line_chars : U64
max_line_chars = 2000

## A page is also capped by its total characters, so the model keeps context.
max_chars : U64
max_chars = 32000

## A line bound from the arguments: a JSON number or a numeric string.
Bound := I64.{
	is_eq : _
	parser_for : encoding -> (state -> Parsed(Bound, state))
		where [
			encoding.parse_i64 : encoding, state -> Parsed(I64, state),
			encoding.parse_str : encoding, state -> Parsed(Str, state),
		]
	parser_for = |encoding| {
		Encoding : encoding
		|state| {
			match encoding.parse_i64(state) {
				Ok(parsed) => Ok({ value: Bound.(parsed.value), rest: parsed.rest })
				Err(_) => {
					parsed = encoding.parse_str(state) ? |InvalidJson(message)| InvalidJson(message)
					number =
						match I64.from_str(parsed.value.trim()) {
							Ok(value) => Ok(value)
							Err(_) => Err(InvalidJson("Line numbers are whole numbers, like 12."))
						}
					Ok({ value: Bound.(number?), rest: parsed.rest })
				}
			}
		}
	}
}

## What a format's parser returns for one value.
Parsed(a, state) : Try({ value : a, rest : state }, [InvalidJson(Str)])

## A JSON field that may be missing or `null`.
Optional(a) : Try(Try(a, [Null]), [Missing])

## A line with the ending it had in the file: `\n`, `\r\n` or none at the end.
Line : {
	text : Str,
	ending : Str,
}

## One page of a read: the text, the first and last lines shown, how many,
## and whether a page limit left more of the requested range for later.
Page : {
	text : Str,
	first : U64,
	last : U64,
	count : U64,
	cut : Bool,
}

## The sentence for a start line past the end of the file.
past_end : Str, U64, U64 -> Str
past_end = |path, total, start_line|
	"File ${path} has ${Tool.lines(total)}. start_line ${start_line.to_str()} is past the end."

## The bracketed note after a cut page.
cut_note : Page, U64 -> Str
cut_note = |page, total| {
	span = "${page.first.to_str()}–${page.last.to_str()} of ${total.to_str()}"
	more = "Read more with start_line: ${(page.last + 1).to_str()}."
	"[Lines ${span}. ${more}]"
}

## The line bound as a signed number, or `Unset` when missing or null.
line_number : Optional(Bound) -> Try(I64, [Unset])
line_number = |field|
	match field {
		Ok(Ok(bound)) => Ok(unwrap(bound))
		_ => Err(Unset)
	}

unwrap : Bound -> I64
unwrap = |Bound.(n)| n

## The last line a read asks for, after clamping to the file.
end_of : Read, U64 -> U64
end_of = |read, total| {
	last =
		match read.end_line {
			Ok(n) => min(n, total)
			Err(Unset) => total
		}
	if last < read.start_line {
		read.start_line
	} else {
		last
	}
}

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

## The lines of a text, keeping each one's ending. A final newline doesn't
## start another line or show up as an extra empty one.
lines_of : Str -> List(Line)
lines_of = |text| {
	parts = Str.split_on(text, "\n")
	last_index = parts.len()
	var $lines = []
	var $i = 0.U64
	for part in parts {
		$i = $i + 1
		if $i < last_index {
			$lines = $lines.append(terminated(part))
		} else if !part.is_empty() {
			$lines = $lines.append({ text: part, ending: "" })
		}
	}
	$lines
}

terminated : Str -> Line
terminated = |part|
	if part.ends_with("\r") {
		{ text: part.drop_suffix("\r"), ending: "\r\n" }
	} else {
		{ text: part, ending: "\n" }
	}

## One page of the selected lines: at most `max_lines` lines and `max_chars`
## characters, stopping at a line boundary.
page_of : List(Line), U64, U64 -> Page
page_of = |lines, first, last| {
	selected = lines.drop_first(first - 1).take_first(last - first + 1)
	var $text = ""
	var $used = 0.U64
	var $shown = 0.U64
	var $full = False
	for line in selected {
		if !$full {
			rendered = rendered_line(line)
			chars = char_count(rendered)
			if $shown >= max_lines or ($shown > 0 and $used + chars > max_chars) {
				$full = True
			} else {
				$text = $text.concat(rendered)
				$used = $used + chars
				$shown = $shown + 1
			}
		}
	}
	{
		text: $text,
		first,
		last: first + $shown - 1,
		count: $shown,
		cut: $shown < selected.len(),
	}
}

## The line as returned: its content cut to `max_line_chars` characters with
## a marker, then its original ending.
rendered_line : Line -> Str
rendered_line = |line| truncate(line.text).concat(line.ending)

truncate : Str -> Str
truncate = |text|
	if char_count(text) <= max_line_chars {
		text
	} else {
		cut = take_chars(text, max_line_chars)
		"${cut}... (line truncated to ${max_line_chars.to_str()} chars)"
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

# Tests

read = |path, start_line, end_line| { path, start_line, end_line }

whole = |path| read(path, 1, Err(Unset))

expect ReadFile.tool.definition.starts_with("{\"function\":{\"description\":\"Read a text file")

expect ReadFile.parse("{\"path\":\"src/main.roc\"}") == Ok(whole("src/main.roc"))

expect ReadFile.parse("{\"path\":\"src/main.roc\",\"start_line\":5,\"end_line\":9}") == Ok(read("src/main.roc", 5, Ok(9)))

# Numbers may be sent as strings.
expect ReadFile.parse("{\"path\":\"src/main.roc\",\"start_line\":\"5\",\"end_line\":\"9\"}") == Ok(read("src/main.roc", 5, Ok(9)))

# Bounds are tolerant: 0, negatives and null clamp or fall back.
expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":0}") == Ok(whole("a.roc"))

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":-5}") == Ok(whole("a.roc"))

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":5,\"end_line\":3}") == Ok(read("a.roc", 5, Ok(5)))

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":5,\"end_line\":0}") == Ok(read("a.roc", 5, Ok(5)))

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":\"-2\"}") == Ok(whole("a.roc"))

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":5,\"end_line\":null}") == Ok(read("a.roc", 5, Err(Unset)))

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":\" 5 \"}") == Ok(read("a.roc", 5, Err(Unset)))

expect ReadFile.parse("{\"path\":\"../x\"}").is_err()

expect ReadFile.parse("{\"file\":\"a.roc\"}") == Err("The path is empty. Give a file path like src/main.roc.")

expect ReadFile.parse("not json") == Err("Invalid arguments for read_file. Send {\"path\": \"<file>\"}.")

expect ReadFile.parse("{\"path\":\"a.roc\",\"start_line\":\"oops\"}") == Err("Invalid arguments for read_file. Send {\"path\": \"<file>\"}.")

expect ReadFile.result(whole("a.roc"), Ok("x = 1\n")) == "x = 1\n"

expect ReadFile.result(whole("a.roc"), Ok("a\r\nb\r\n")) == "a\r\nb\r\n"

expect ReadFile.result(whole("a.roc"), Ok("  \n")) == "The file a.roc is empty."

expect ReadFile.result(read("a.roc", 5, Err(Unset)), Ok("")) == "File a.roc has 0 lines. start_line 5 is past the end."

expect ReadFile.result(whole("a.roc"), Err(NotFound)) == "File not found: a.roc."

expect ReadFile.result(whole("src"), Err(IsADirectory)) == "src is a directory, not a file. Use list_dir to see what is in it."

# Ranges are 1-based and inclusive, keeping line endings.
expect ReadFile.result(read("a.roc", 2, Ok(3)), Ok("a\nb\nc\nd\n")) == "b\nc\n"

expect ReadFile.result(read("a.roc", 2, Ok(3)), Ok("a\r\nb\r\nc\r\nd\r\n")) == "b\r\nc\r\n"

# The last line without a final newline has none in the result either.
expect ReadFile.result(read("a.roc", 2, Ok(2)), Ok("a\nb")) == "b"

expect ReadFile.result(read("a.roc", 3, Ok(4)), Ok("a\nb\nc\nd\n")) == "c\nd\n"

# End before start still returns one line.
expect ReadFile.result(read("a.roc", 3, Ok(1)), Ok("a\nb\nc\nd\n")) == "c\n"

# start_line past the end gets a sentence.
expect ReadFile.result(read("a.roc", 5, Err(Unset)), Ok("a\nb\nc\nd\n")) == "File a.roc has 4 lines. start_line 5 is past the end."

expect ReadFile.result(read("a.roc", 2, Err(Unset)), Ok("a\n")) == "File a.roc has 1 line. start_line 2 is past the end."

# A page is at most 300 lines, with a note and where to continue.
expect {
	text = Str.repeat("x\n", 1240)
	result = ReadFile.result(read("a.roc", 301, Ok(900)), Ok(text))
	kept = Str.repeat("x\n", 300)
	result == "${kept}[Lines 301–600 of 1240. Read more with start_line: 601.]"
}

# A last page shows no note.
expect {
	text = Str.repeat("x\n", 400)
	ReadFile.result(read("a.roc", 301, Err(Unset)), Ok(text)) == Str.repeat("x\n", 100)
}

# The note for the user says which page when cut.
expect ReadFile.note(read("a.roc", 301, Err(Unset)), Ok(Str.repeat("x\n", 1240))) == "lines 301–600 of 1240"

expect ReadFile.note(whole("a.roc"), Ok("a\nb\n")) == "2 lines"

expect ReadFile.note(whole("a.roc"), Ok("x")) == "1 line"

expect ReadFile.note(whole("a.roc"), Ok("")) == "empty"

expect ReadFile.note(read("a.roc", 5, Err(Unset)), Ok("")) == "past the end"

expect ReadFile.note(read("a.roc", 5, Err(Unset)), Ok("a\nb\n")) == "past the end"

expect ReadFile.note(whole("a.roc"), Err(NotFound)) == "not found"

expect ReadFile.note(whole("a.roc"), Err(IsADirectory)) == "a directory"

# Long lines are cut at 2000 Unicode characters, with a marker after them.
expect {
	long = Str.repeat("é", 2001)
	result = ReadFile.result(whole("a.roc"), Ok(long))
	first = Str.repeat("é", 2000)
	result == "${first}... (line truncated to 2000 chars)"
}

expect ReadFile.result(whole("a.roc"), Ok("é\n")) == "é\n"

# Many long lines are also capped by total characters, at a line boundary.
expect {
	text = Str.repeat("${Str.repeat("x", 1990)}\n", 20)
	result = ReadFile.result(whole("a.roc"), Ok(text))
	page = page_of(lines_of(text), 1, 20)
	note_ok = result.ends_with("[Lines 1–${page.count.to_str()} of 20. Read more with start_line: ${(page.count + 1).to_str()}.]")
	note_ok and page.cut and page.count < 20
}

# A final newline doesn't add a line.
expect lines_of("a\nb\n").len() == 2

expect lines_of("a\nb").len() == 2

expect lines_of("").len() == 0

expect lines_of("a\r\nb\r\n") == [{ text: "a", ending: "\r\n" }, { text: "b", ending: "\r\n" }]

expect char_count("aé😀") == 3

expect take_chars("aé😀", 2) == "aé"
