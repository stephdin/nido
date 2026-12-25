import ../Glob
import ../Tool
import ./ReadFile

## The `grep` tool: its entry in `Tools.all`, the argument check, the path
## selection and the literal search results for the model.
Grep :: [].{

	## A checked search: literal pattern, path, optional include glob and
	## 0-based match offset.
	Query : {
		pattern : Str,
		path : Str,
		include : Try(Str, [Unset]),
		offset : U64,
	}

	## The matches found so far: the total count and the requested page.
	State : {
		pattern : Str,
		offset : U64,
		total : U64,
		matches : List(Str),
	}

	## What `Tools.perform!` gathers: the state after reading files, or why
	## the walk failed.
	Outcome : Try(State, [NotFound, Other(Str)])

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "search file contents",
		verb: "search",
		doing: "searching",
		default: Allow,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Find literal text in files under a project path.",
					"Use a path relative to the project root, like . or src.",
					"pattern is case-sensitive literal text, not a regular expression.",
					"include is an optional glob over paths, like *.roc or src/**/*.roc.",
					"One result per matching line: path:line: text.",
					"At most 50 matches per call; use offset to see more.",
				]),
				parameters: {
					type: "object",
					properties: {
						pattern: Tool.string("Exact text to find."),
						path: Tool.string("File or folder to search. Defaults to ."),
						include: Tool.string("Optional path glob, like *.roc or src/**/*.roc."),
						offset: Tool.integer("First match to show, 0-based. Defaults to 0."),
					},
					required: ["pattern"],
				},
			},
		}),
	}

	## The search arguments, or the message for the model.
	parse : Str -> Try(Query, Str)
	parse = |arguments| {
		invalid = "Invalid arguments for grep. Send {\"pattern\": \"<text>\"}."
		args : {
			pattern : Try(Str, [Missing]),
			path : Try(Str, [Missing]),
			include : Tool.Optional(Str),
			offset : Tool.Optional(Tool.IntArg),
		}
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid)
			}
		pattern =
			match args.pattern {
				Ok(text) => text
				Err(Missing) => ""
			}
		if pattern.is_empty() {
			return Err("The pattern is empty. Give text to find.")
		}
		raw_path =
			match args.path {
				Ok(text) => text
				Err(Missing) => ""
			}
		path =
			if raw_path.trim().is_empty() {
				"."
			} else {
				Tool.check_path(raw_path)?
			}
		include =
			match args.include {
				Ok(Ok(text)) if !text.trim().is_empty() => Ok(text.trim())
				_ => Err(Unset)
			}
		offset =
			match Tool.optional_int(args.offset) {
				Ok(n) if n > 0 => n.to_u64_try() ?? 0
				_ => 0
			}
		Ok({ pattern, path, include, offset })
	}

	## The paths to read: matching `include`, not `.git/`, sorted.
	select : Query, List(Str) -> List(Str)
	select = |query, paths| {
		chosen =
			paths.keep_if(
				|path| {
					!hidden(path)
						and match query.include {
							Ok(pattern) => Glob.matches(pattern, path)
							Err(Unset) => True
						}
				},
			)
		chosen.sort_with(|a, b| Tool.compare(a, b))
	}

	## An empty search state, before any file is read.
	start : Query -> State
	start = |query| { pattern: query.pattern, offset: query.offset, total: 0, matches: [] }

	## Add one read file to the state: matching lines join the page and the
	## total counts every match. Unreadable or binary files are skipped.
	add : State, Str, ReadFile.Outcome -> State
	add = |state, path, outcome|
		match outcome {
			Err(_) => state
			Ok(text) => {
				lines = Str.split_on(Str.replace_each(text, "\r\n", "\n"), "\n")
				var $state = state
				var $line_number = 0.U64
				for line in lines {
					$line_number = $line_number + 1
					if line.contains(state.pattern) {
						if $state.total >= state.offset and $state.matches.len() < max_matches {
							line_text = ReadFile.cut_line(line)
							number = $line_number.to_str()
							formatted = "${path}:${number}: ${line_text}"
							$state = { ..$state, matches: $state.matches.append(formatted) }
						}
						$state = { ..$state, total: $state.total + 1 }
					}
				}
				$state
			}
		}

	## The text the model gets back: matching lines, or the first page with
	## a note.
	result : Query, Outcome -> Str
	result = |query, outcome|
		match outcome {
			Ok(state) if state.total == 0 => "No matches for ${query.pattern}."
			Ok(state) if query.offset >= state.total => {
				past_end(query.pattern, state.total, query.offset)
			}
			Ok(state) if state.total - query.offset <= max_matches =>
				Str.join_with(state.matches, "\n")
			Ok(state) => {
				first = query.offset + 1
				last = query.offset + state.matches.len()

				"${Str.join_with(state.matches, "\n")}\n${page_note(first, last, state.total)}"
			}
			Err(NotFound) => "Path not found: ${query.path}."
			Err(Other(message)) => "Could not search ${query.path}: ${message}."
		}

	## A few words for the user about how it went, like `12 matches`.
	note : Query, Outcome -> Str
	note = |_query, outcome|
		match outcome {
			Ok(state) if state.total == 0 => "no matches"
			Ok(state) => count_matches(state.total)
			Err(NotFound) => "not found"
			Err(Other(message)) => "could not search: ${message}"
		}
}

name : Str
name = "grep"

max_matches : U64
max_matches = 50

count_matches : U64 -> Str
count_matches = |n| if (n == 1) "1 match" else "${n.to_str()} matches"

past_end : Str, U64, U64 -> Str
past_end = |pattern, total, offset| {
	found = count_matches(total)
	"Found ${found} for ${pattern}. offset ${offset.to_str()} is past the end."
}

page_note : U64, U64, U64 -> Str
page_note = |first, last, total| {
	next = last.to_str()
	span = "${first.to_str()}–${last.to_str()} of ${total.to_str()}"
	"[Showing matches ${span}. Use offset: ${next}.]"
}

hidden : Str -> Bool
hidden = |path| {
	segments = Str.split_on(path, "/").map(|segment| segment.with_ascii_lowercased())
	segments.contains(".git") or segments.contains(".env")
}

# Tests

query = |pattern| { pattern, path: ".", include: Err(Unset), offset: 0 }

at = |pattern, offset| { pattern, path: "src", include: Err(Unset), offset }

with_include = |include| { pattern: "foo", path: ".", include: Ok(include), offset: 0 }

expect Grep.parse("{\"pattern\":\"foo\"}") == Ok(query("foo"))

expect Grep.parse("{\"pattern\":\"foo\",\"path\":\"src\",\"include\":\"*.roc\",\"offset\":\"5\"}") == Ok({ pattern: "foo", path: "src", include: Ok("*.roc"), offset: 5 })

expect Grep.parse("{\"pattern\":\"foo\",\"include\":null}") == Ok(query("foo"))

expect Grep.parse("{\"pattern\":\"\"}") == Err("The pattern is empty. Give text to find.")

expect Grep.parse("{\"path\":\"src\"}") == Err("The pattern is empty. Give text to find.")

expect Grep.parse("not json") == Err("Invalid arguments for grep. Send {\"pattern\": \"<text>\"}.")

expect Grep.parse("{\"pattern\":\"foo\",\"path\":\"../x\"}").is_err()

# Path selection skips .git, applies include and sorts.
expect Grep.select(query("foo"), ["src/b.roc", ".git/config", "a.txt", "src/a.roc"]) == ["a.txt", "src/a.roc", "src/b.roc"]

# Any `.env`, at the root or nested, is never searched.
expect Grep.select(query("foo"), ["a.roc", ".env", "docs/.env", "docs/ENV.txt"]) == ["a.roc", "docs/ENV.txt"]

expect Grep.select(with_include("**/*.roc"), ["a.txt", "src/b.roc", "a.roc", "src/a.roc"]) == ["a.roc", "src/a.roc", "src/b.roc"]

expect Grep.select(with_include("*.roc"), ["a.txt", "src/a.roc", "a.roc"]) == ["a.roc"]

expect {
	s1 = Grep.add(Grep.start(query("foo")), "a.roc", Ok("foo line\nbar\nfoo again\n"))
	s2 = Grep.add(s1, "b.roc", Ok("FOO\nfoo\r\n"))
	s3 = Grep.add(s2, "c.roc", Err(Other("binary")))
	Grep.result(query("foo"), Ok(s3)) == "a.roc:1: foo line\na.roc:3: foo again\nb.roc:2: foo"
}

# One result per matching line, even with several hits on it.
expect {
	state = Grep.add(Grep.start(query("foo")), "a.roc", Ok("foo foo foo\n"))
	Grep.result(query("foo"), Ok(state)) == "a.roc:1: foo foo foo"
}

# Long matching lines are cut like read_file.
expect {
	line = Str.repeat("a", 2000).concat("foo")
	state = Grep.add(Grep.start(query("foo")), "a.roc", Ok(line))
	result = Grep.result(query("foo"), Ok(state))
	result.ends_with("... (line truncated to 2000 chars)") and result.contains("a.roc:1: ")
}

expect Grep.result(query("zzz"), Ok(Grep.start(query("zzz")))) == "No matches for zzz."

expect Grep.note(query("zzz"), Ok(Grep.start(query("zzz")))) == "no matches"

# More than 50 matches are paged with a note and where to continue.
expect {
	state = Grep.add(Grep.start(query("hit")), "a.roc", Ok(Str.repeat("hit\n", 60)))
	first = Grep.result(query("hit"), Ok(state))
	first.contains("a.roc:1: hit") and first.ends_with("[Showing matches 1–50 of 60. Use offset: 50.]")
}

expect {
	state = Grep.add(Grep.start(at("hit", 50)), "a.roc", Ok(Str.repeat("hit\n", 60)))
	last = Grep.result(at("hit", 50), Ok(state))
	last.starts_with("a.roc:51: hit") and !last.contains("[Showing")
}

expect {
	state = Grep.add(Grep.start(query("foo")), "a.roc", Ok("foo\nfoo\nfoo\n"))
	Grep.result(at("foo", 10), Ok(state)) == "Found 3 matches for foo. offset 10 is past the end."
}

expect {
	state = Grep.add(Grep.start(query("foo")), "a.roc", Ok("foo\n"))
	Grep.note(query("foo"), Ok(state)) == "1 match"
}

expect {
	state = Grep.add(Grep.start(query("foo")), "a.roc", Ok("foo\nfoo\nfoo\n"))
	Grep.note(query("foo"), Ok(state)) == "3 matches"
}

expect Grep.result(at("foo", 0), Err(NotFound)) == "Path not found: src."

expect Grep.result(query("foo"), Err(Other("denied"))) == "Could not search .: denied."

expect Grep.note(query("foo"), Err(NotFound)) == "not found"
