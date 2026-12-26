import ../Glob
import ../Page
import ../ProjectPath
import ../Text
import ../Tool

## The `find_path` tool: its entry in `Tools.all`, the argument check and the
## matching file paths for the model.
FindPath :: [].{

	## A checked search: glob pattern and 0-based path offset.
	Query : {
		pattern : Str,
		offset : U64,
	}

	## What `Tools.Files.walk!` returns for the project root.
	Outcome : Try(List(Str), [NotFound, Other(Str)])

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "find files by name",
		verb: "find",
		doing: "finding",
		default: Allow,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Find project files whose paths match a glob pattern.",
					"Patterns are relative to the project root, like **/*.roc or src/*.roc.",
					"** matches any folders, * one name, and ? one character.",
					"Returns file paths only; use list_dir for folders.",
					"At most 50 paths per call; use offset to see more.",
				]),
				parameters: {
					type: "object",
					properties: {
						pattern: Tool.string("Glob pattern, like **/*.roc or src/*.roc."),
						offset: Tool.integer("First match to show, 0-based. Defaults to 0."),
					},
					required: ["pattern"],
				},
			},
		}),
	}

	## The glob and offset, or the message for the model.
	parse : Str -> Try(Query, Str)
	parse = |arguments| {
		invalid = "Invalid arguments for find_path. Send {\"pattern\": \"**/*.roc\"}."
		args : {
			pattern : Try(Str, [Missing]),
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
			return Err("The pattern is empty. Give a glob like **/*.roc.")
		}
		Ok({ pattern, offset: Page.offset(args.offset) })
	}

	## The text the model gets back: matching paths, sorted and paged by 50.
	result : Query, Outcome -> Str
	result = |query, outcome|
		match outcome {
			Ok(paths) => {
				matched = matching(query.pattern, paths)
				total = matched.len()
				if total == 0 {
					"No files match ${query.pattern}."
				} else if query.offset >= total {
					found = Text.counted(total, "file", "files")
					Page.past_end("Found ${found} matching ${query.pattern}.", query.offset)
				} else {
					Page.show({
						noun: "matches",
						lines: matched.drop_first(query.offset).take_first(max_paths),
						offset: query.offset,
						total,
					})
				}
			}
			Err(NotFound) => "Could not find files: the project folder was not found."
			Err(Other(message)) => "Could not find files: ${message}."
		}

	## A few words for the user about how it went, like `3 files`.
	note : Query, Outcome -> Str
	note = |query, outcome|
		match outcome {
			Ok(paths) =>
				match matching(query.pattern, paths).len() {
					0 => "no files"
					n => Text.counted(n, "file", "files")
				}
			Err(NotFound) => "not found"
			Err(Other(message)) => "could not search: ${message}"
		}
}

name : Str
name = "find_path"

max_paths : U64
max_paths = 50

matching : Str, List(Str) -> List(Str)
matching = |pattern, paths| {
	chosen =
		paths.keep_if(
			|path| !ProjectPath.contains(path, ".env") and Glob.matches(pattern, path),
		)
	chosen.sort_with(|a, b| Text.compare(a, b))
}

# Tests

expect FindPath.parse("{\"pattern\":\"**/*.roc\"}") == Ok({ pattern: "**/*.roc", offset: 0 })

expect FindPath.parse("{\"pattern\":\"src/*.roc\",\"offset\":\"5\"}") == Ok({ pattern: "src/*.roc", offset: 5 })

expect FindPath.parse("{\"pattern\":\"**/*.roc\",\"offset\":-2}") == Ok({ pattern: "**/*.roc", offset: 0 })

expect FindPath.parse("{}") == Err("The pattern is empty. Give a glob like **/*.roc.")

expect FindPath.parse("not json") == Err("Invalid arguments for find_path. Send {\"pattern\": \"**/*.roc\"}.")

# Matches are sorted alphabetically, files only.
expect FindPath.result({ pattern: "**/*.roc", offset: 0 }, Ok(["src/b.roc", "a.txt", "a.roc", "src/a.roc"])) == "a.roc\nsrc/a.roc\nsrc/b.roc"

expect FindPath.result({ pattern: "*.roc", offset: 0 }, Ok(["src/b.roc", "a.roc"])) == "a.roc"

# Any `.env` is skipped, even when the glob matches it.
expect FindPath.result({ pattern: "**/.env", offset: 0 }, Ok([".env", "docs/.env"])) == "No files match **/.env."

expect FindPath.result({ pattern: "**/*.roc", offset: 0 }, Ok(["a.txt"])) == "No files match **/*.roc."

# More than 50 paths are paged with the same note as grep.
expect {
	var $files = []
	var $i = 0.U64
	while $i < 60 {
		$files = $files.append("f${$i.to_str()}.roc")
		$i = $i + 1
	}
	first = FindPath.result({ pattern: "*.roc", offset: 0 }, Ok($files))
	first.ends_with("[Showing matches 1–50 of 60. Use offset: 50.]")
}

expect {
	var $files = []
	var $i = 0.U64
	while $i < 60 {
		$files = $files.append("f${$i.to_str()}.roc")
		$i = $i + 1
	}
	last = FindPath.result({ pattern: "*.roc", offset: 50 }, Ok($files))
	Str.split_on(last, "\n").len() == 10 and !last.contains("[Showing")
}

expect FindPath.result({ pattern: "*.roc", offset: 10 }, Ok(["a.roc", "b.roc", "c.roc"])) == "Found 3 files matching *.roc. offset 10 is past the end."

expect FindPath.result({ pattern: "*.roc", offset: 0 }, Err(NotFound)) == "Could not find files: the project folder was not found."

expect FindPath.note({ pattern: "*.roc", offset: 0 }, Ok(["a.roc", "b.roc"])) == "2 files"

expect FindPath.note({ pattern: "*.roc", offset: 0 }, Ok(["a.txt"])) == "no files"

expect FindPath.note({ pattern: "*.roc", offset: 0 }, Err(Other("denied"))) == "could not search: denied"
