## The house rules a machine can check, one file's text at a time: the rings,
## who prints, line width, function length, record layout, module docs and
## retired words. Pure.
Lint :: [].{

	## A rule broken at a line. `path` is relative to the repository, with `/`.
	Problem : {
		path : Str,
		line : U64,
		message : Str,
	}

	## Every problem in one file. After `# Tests`, lines may be long and crowded.
	check : Str, Str -> List(Problem)
	check = |path, text| {
		var $problems = module_doc(path, text).concat(long(path, text))
		var $n = 0.U64
		var $tests = False
		for raw in Str.split_on(text, "\n") {
			$n = $n + 1
			line = raw.drop_suffix("\r")
			if line.starts_with("# Tests") {
				$tests = True
			}
			layout = if ($tests) [] else too_wide(line).concat(crowded(line))
			house =
				rings(path, line)
					.concat(prints(path, line))
					.concat(errors(line))
					.concat(retired(line))
			for message in house.concat(layout) {
				$problems = $problems.append({ path, line: $n, message })
			}
		}
		$problems
	}

	## Where the module tree in architecture.md and the files differ.
	tree : Str, List(Str) -> List(Problem)
	tree = |doc, files| {
		listed = tree_entries(doc)
		gone =
			listed
				.keep_if(|entry| !files.contains(entry.path))
				.map(
					|{ path, line }| {
						message = "The module tree lists ${path}, which doesn't exist."
						{ path: "docs/architecture.md", line, message }
					},
				)
		missing =
			files
				.keep_if(|path| !listed.any(|entry| entry.path == path))
				.map(
					|path| {
						message = "Add this file to the module tree in docs/architecture.md."
						{ path, line: 1, message }
					},
				)
		gone.concat(missing)
	}

	## `src/agent/Agent.roc:12: …`, the way editors link it.
	format : Problem -> Str
	format = |p| "${p.path}:${p.line.to_str()}: ${p.message}"

	## The last line: how many problems in how many files.
	summary : U64, U64 -> Str
	summary = |problems, files| {
		found =
			match problems {
				0 => "No problems"
				1 => "1 problem"
				n => "${n.to_str()} problems"
			}
		"${found} in ${files.to_str()} files."
	}
}

## The module's `##` doc stands right above its block, `Name ::` or `Name :=`.
module_doc : Str, Str -> List(Problem)
module_doc = |path, text| {
	name = (Str.split_on(path, "/").last() ?? path).drop_suffix(".roc")
	var $n = 0.U64
	var $above = ""
	for line in Str.split_on(text, "\n") {
		$n = $n + 1
		if line.starts_with("${name} ::") or line.starts_with("${name} :=") {
			if $above.starts_with("##") {
				return []
			}
			message = "Put a ## line above ${name} saying what it is for."
			return [{ path, line: $n, message }]
		}
		$above = line
	}
	[]
}

## The `.roc` files in the code block under `## The modules`: a folder ends in
## `/`, and each level is two spaces deeper.
tree_entries : Str -> List({ path : Str, line : U64 })
tree_entries = |doc| {
	var $entries = []
	var $folders = []
	var $n = 0.U64
	var $place = Before
	for raw in Str.split_on(doc, "\n") {
		$n = $n + 1
		line = raw.trim_end()
		text = line.trim_start()
		if text.starts_with("## ") {
			$place = if (text == "## The modules") Section else Before
		} else if text.starts_with("```") {
			$place = if ($place == Section) Tree else Before
		} else if $place == Tree {
			level = (line.count_utf8_bytes() - text.count_utf8_bytes()) // 2
			name = Str.split_on(text, " ").first() ?? ""
			$folders = $folders.take_first(level)
			if name.ends_with("/") {
				$folders = $folders.append(name.drop_suffix("/"))
			} else if name.ends_with(".roc") {
				path = Str.join_with($folders.append(name), "/")
				$entries = $entries.append({ path, line: $n })
			}
		}
	}
	$entries
}

max_lines : U64
max_lines = 50

## Functions that don't fit on a screen, from `name = |…|` to the end of the body.
long : Str, Str -> List(Problem)
long = |path, text| {
	lines = Str.split_on(text, "\n")
	var $rest = lines
	var $problems = []
	var $n = 0.U64
	for line in lines {
		if line.starts_with("# Tests") {
			return $problems
		}
		$n = $n + 1
		$rest = $rest.drop_first(1)
		match function_name(line) {
			Ok(name) => {
				size = 1 + body_lines($rest, depth(line))
				if size > max_lines {
					limit = max_lines.to_str()
					message =
						"${name} is ${size.to_str()} lines; keep functions within ${limit}."
					$problems = $problems.append({ path, line: $n, message })
				}
			}
			Err(None) => {}
		}
	}
	$problems
}

## The name a line defines a function under.
function_name : Str -> Try(Str, [None])
function_name = |line|
	match Str.split_on(line.trim_start(), " = |") {
		[name, _, ..] if !name.contains(" ") => Ok(name)
		_ => Err(None)
	}

## How many of the lines after a definition belong to it: the deeper ones, and at
## its own depth the ones that close a bracket or the arguments.
body_lines : List(Str), U64 -> U64
body_lines = |lines, outer| {
	var $n = 0.U64
	var $last = 0.U64
	for line in lines {
		$n = $n + 1
		text = line.trim()
		closes = ["}", ")", "]", "|"].any(|mark| text.starts_with(mark))
		if depth(line) > outer or (depth(line) == outer and closes) {
			$last = $n
		} else if !text.is_empty() {
			return $last
		}
	}
	$last
}

## Leading tabs; a blank line has none.
depth : Str -> U64
depth = |line| {
	text = line.trim_start()
	if (text.is_empty()) 0 else line.count_utf8_bytes() - text.count_utf8_bytes()
}

max_width : U64
max_width = 100

## Columns as the editor shows them: a tab moves to the next multiple of 4.
width : Str -> U64
width = |line| {
	var $columns = 0.U64
	for byte in line.to_utf8() {
		if byte == '\t' {
			$columns = $columns + 4 - $columns % 4
		} else if byte < 0x80 or byte >= 0xC0 {
			# Continuation bytes belong to the character before.
			$columns = $columns + 1
		}
	}
	$columns
}

## Package URLs can't be broken, so they may pass.
too_wide : Str -> List(Str)
too_wide = |line| {
	columns = width(line)
	if columns > max_width and !line.contains("https://") {
		["${columns.to_str()} columns; keep lines within ${max_width.to_str()}."]
	} else {
		[]
	}
}

## A record type with three or more fields on one line. Comments and strings
## don't count; a field type is written `name : Type`, a value `name: value`.
crowded : Str -> List(Str)
crowded = |line| {
	if line.trim_start().starts_with("#") {
		return []
	}

	# One frame per open bracket: the commas right inside it, and whether it
	# is a record with a field type.
	var $frames = []
	var $two_back = ' '
	var $one_back = ' '
	var $last_visible = ' '
	var $found = False
	for byte in without_strings(line) {
		if byte == '{' or byte == '(' or byte == '[' {
			$frames = $frames.append({ brace: byte == '{', commas: 0, typed: False })
		} else if byte == '}' or byte == ')' or byte == ']' {
			match $frames.last() {
				Ok(frame) => {
					trailing = if ($last_visible == ',') 1 else 0
					if frame.brace and frame.typed and frame.commas + 1 - trailing >= 3 {
						$found = True
					}
					$frames = $frames.drop_last(1)
				}
				Err(_) => {}
			}
		} else if byte == ',' {
			$frames = on_top($frames, |frame| { ..frame, commas: frame.commas + 1 })
		} else if byte == ' ' and $one_back == ':' and $two_back == ' ' {
			$frames = on_top($frames, |frame| { ..frame, typed: frame.brace })
		}
		$two_back = $one_back
		$one_back = byte
		if byte != ' ' {
			$last_visible = byte
		}
	}

	if $found {
		["A record type with 3 or more fields goes one field per line."]
	} else {
		[]
	}
}

## The line's bytes, each string left as its two quotes.
without_strings : Str -> List(U8)
without_strings = |line| {
	var $kept = []
	var $in_string = False
	var $escaped = False
	for byte in line.to_utf8() {
		if $escaped {
			$escaped = False
		} else if $in_string and byte == '\\' {
			$escaped = True
		} else if byte == '"' {
			$in_string = !$in_string
			$kept = $kept.append(byte)
		} else if !$in_string {
			$kept = $kept.append(byte)
		}
	}
	$kept
}

## The stack with its top frame changed.
on_top = |frames, change|
	match frames.last() {
		Ok(top) => frames.drop_last(1).append(change(top))
		Err(_) => frames
	}

## In `src/`, the pure rings don't import `pf.*`, and a ring imports only the
## rings inside it: llm, agent, config, then cli and adapters, then main.roc.
rings : Str, Str -> List(Str)
rings = |path, line| {
	if !path.starts_with("src/") or !line.starts_with("import ") {
		return []
	}

	target = Str.split_on(line.drop_prefix("import "), " ").first() ?? ""
	from = ring(path)
	if target.starts_with("pf.") {
		if rank(from) <= 2 {
			effect = target.drop_prefix("pf.")
			["${from}/ is pure: no ${effect} here; take the effect through a port."]
		} else {
			[]
		}
	} else if target.starts_with(".") {
		to = ring(resolved(path, target))
		if to == from or rank(to) < rank(from) {
			[]
		} else {
			["${from}/ can't import ${to}/: each ring sees only the rings inside it."]
		}
	} else {
		[]
	}
}

## In `src/cli/`, only `Print` writes to stdout and stderr.
prints : Str, Str -> List(Str)
prints = |path, line| {
	writes = line.starts_with("import pf.Stdout") or line.starts_with("import pf.Stderr")
	if writes and path.starts_with("src/cli/") and path != "src/cli/Print.roc" {
		["Only Print writes in cli/: call it instead."]
	} else {
		[]
	}
}

## What `ErrorView` words goes to stderr, through `Print.error!` or `error_line!`.
errors : Str -> List(Str)
errors = |line| {
	to_stdout =
		["text", "line", "block"].any(|name| line.contains("Print.${name}!(ErrorView."))
	if to_stdout {
		["What failed goes to stderr: print it with Print.error! or Print.error_line!."]
	} else {
		[]
	}
}

## The ring a file in `src/` belongs to: its folder, or `main` for main.roc.
ring : Str -> Str
ring = |path|
	match Str.split_on(path, "/") {
		["src", "main.roc"] => "main"
		["src", folder, ..] => folder
		_ => path
	}

## Inner rings first; `cli` and `adapters` share a ring and don't see each other.
rank : Str -> U64
rank = |ring_name|
	match ring_name {
		"llm" => 0
		"agent" => 1
		"config" => 2
		"cli" | "adapters" => 3
		_ => 4
	}

## The repository path an import points to, from the file that imports it.
resolved : Str, Str -> Str
resolved = |path, relative| {
	var $segments = Str.split_on(path, "/").drop_last(1)
	for segment in Str.split_on(relative, "/") {
		if segment == ".." {
			$segments = $segments.drop_last(1)
		} else if segment != "." {
			$segments = $segments.append(segment)
		}
	}
	Str.join_with($segments, "/")
}

## Words the vocabulary retired, with the word to use instead.
retired_words : List((Str, Str))
retired_words = [("round", "step"), ("rounds", "steps")]

## Retired words in comments.
retired : Str -> List(Str)
retired = |line| {
	comment = line.trim_start()
	if !comment.starts_with("#") {
		return []
	}

	words = Str.split_on(plain(comment.with_ascii_lowercased()), " ")
	var $messages = []
	for (old, new) in retired_words {
		if words.contains(old) {
			$messages = $messages.append("Say ${new}, not ${old}.")
		}
	}
	$messages
}

## Punctuation turned into spaces, so words split cleanly.
plain : Str -> Str
plain = |text| {
	var $text = text
	for mark in [".", ",", ";", ":", "(", ")", "`", "\"", "'", "!", "?"] {
		$text = Str.replace_each($text, mark, " ")
	}
	$text
}

# Tests

expect Lint.format({ path: "src/a/B.roc", line: 3, message: "Say step, not round." }) == "src/a/B.roc:3: Say step, not round."

expect Lint.summary(0, 41) == "No problems in 41 files."

expect Lint.summary(1, 41) == "1 problem in 41 files."

expect Lint.summary(3, 41) == "3 problems in 41 files."

# A module with a doc, a long line and a crowded record.
things = "## Things.\nThings :: [].{\n\tT : { a : A, b : B, c : C }\n}\n"

expect Lint.check("src/llm/Things.roc", things) == [{ path: "src/llm/Things.roc", line: 3, message: "A record type with 3 or more fields goes one field per line." }]

# Tests may be long and crowded.
expect Lint.check("src/llm/Things.roc", "## Things.\nThings :: [].{}\n# Tests\nexpect { a : A, b : B, c : C }\n") == []

expect module_doc("src/llm/Things.roc", "import ./X\n\nThings :: [].{}") == [{ path: "src/llm/Things.roc", line: 3, message: "Put a ## line above Things saying what it is for." }]

expect module_doc("src/llm/Things.roc", "## Things.\nThings := {}.{}") == []

# A function of 50 lines fits, one of 51 doesn't; what follows it doesn't count.
function = |lines| "\tgo! = |x| {\n${Str.repeat("\t\ta\n", lines - 2)}\t}\n\n\t## Next.\n\tb = 1\n"

expect long("a.roc", function(50)) == []

expect long("a.roc", "\n${function(51)}") == [{ path: "a.roc", line: 2, message: "go! is 51 lines; keep functions within 50." }]

expect long("a.roc", "# Tests\n${function(51)}") == []

expect body_lines(["\ta", "", "\tb", "", "next = 1"], 0) == 3

expect function_name("\tx = y.map(|z| z)") == Err(None)

modules = "# Doc\n```\nold/\n  X.roc\n```\n## The modules\n\n```\nsrc/\n  main.roc    the app\n  llm/        a library\n    Sse.roc   events\n  cli/\n    Repl.roc\n```\n"

expect tree_entries(modules).map(|entry| entry.path) == ["src/main.roc", "src/llm/Sse.roc", "src/cli/Repl.roc"]

expect Lint.tree(modules, ["src/main.roc", "src/llm/Sse.roc", "src/cli/Repl.roc"]) == []

expect Lint.tree(modules, ["src/main.roc", "src/llm/Sse.roc", "src/llm/Chat.roc"]) == [{ path: "docs/architecture.md", line: 14, message: "The module tree lists src/cli/Repl.roc, which doesn't exist." }, { path: "src/llm/Chat.roc", line: 1, message: "Add this file to the module tree in docs/architecture.md." }]

# main.roc is an app, without a block.
expect module_doc("src/main.roc", "app [main!] {}") == []

expect width("\tab") == 6

expect width("\t\tx") == 9

expect width("› …") == 3

expect too_wide(Str.repeat("x", 100)) == []

expect too_wide(Str.repeat("x", 101)) == ["101 columns; keep lines within 100."]

expect too_wide("\tpf: platform \"https://${Str.repeat("x", 100)}\"") == []

expect crowded("\tT : { a : A, b : B, c : C }") != []

expect crowded("\tT : { a : A, b : B }") == []

# Values, strings and comments don't count.
expect crowded("\tx = { a: 1, b: 2, c: 3 }") == []

expect crowded("\ts = \"{ a : A, b : B, c : C }\"") == []

expect crowded("\t## Like `{ a : A, b : B, c : C }`.") == []

# Commas in a nested list or tuple belong to it.
expect crowded("\tQ(a) : { question : Str, items : List((Str, Str, a)) }") == []

expect crowded("\tf : X -> { id : Str, function : { name : Str, arguments : Str, x : Str } }") != []

# A trailing comma adds no field.
expect crowded("\tT : { a : A, b : B, }") == []

expect rings("src/agent/Agent.roc", "import ../llm/Chat") == []

expect rings("src/agent/tools/EditFile.roc", "import ../Tool") == []

expect rings("src/llm/Chat.roc", "import ../agent/Tools") == ["llm/ can't import agent/: each ring sees only the rings inside it."]

expect rings("src/cli/Repl.roc", "import ../adapters/Files") == ["cli/ can't import adapters/: each ring sees only the rings inside it."]

expect rings("src/main.roc", "import ./adapters/Files") == []

expect rings("src/config/Config.roc", "import pf.Path") == ["config/ is pure: no Path here; take the effect through a port."]

expect rings("src/adapters/Files.roc", "import pf.Path") == []

expect rings("src/config/Config.roc", "import \"template.txt\" as text : Str") == []

# Outside src/, there are no rings.
expect rings("lint/main.roc", "import pf.Stdout") == []

expect prints("src/cli/Repl.roc", "import pf.Stdout") == ["Only Print writes in cli/: call it instead."]

expect prints("src/cli/commands/SwitchModel.roc", "import pf.Stderr") != []

expect prints("src/cli/Print.roc", "import pf.Stdout") == []

expect prints("src/cli/Read.roc", "import pf.Stdin") == []

expect prints("src/adapters/Files.roc", "import pf.Stdout") == []

expect resolved("src/agent/tools/EditFile.roc", "../../llm/Chat") == "src/llm/Chat"

expect errors("\tPrint.block!(${"ErrorView"}.error(err))") == ["What failed goes to stderr: print it with Print.error! or Print.error_line!."]

expect errors("\tPrint.error!(ErrorView.error(err))") == []

expect errors("\tPrint.block!(View.help)") == []

expect resolved("src/main.roc", "./cli/Repl") == "src/cli/Repl"

expect retired("\t## How many rounds one turn may run.") == ["Say steps, not rounds."]

expect retired("\t# One round, (round).") == ["Say step, not round."]

expect retired("\tx = y.round_to_u64_try()") == []

expect retired("\t# Around the loop.") == []
