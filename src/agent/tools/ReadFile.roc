import ../Tool

## The `read_file` tool: its entry in `Tools.all`, the argument check and
## the text for the model.
ReadFile :: [].{

	## What `Tools.Files.read_file!` returns.
	Outcome : Try(Str, [NotFound, IsADirectory, Other(Str)])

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
				]),
				parameters: {
					type: "object",
					properties: { path: Tool.file_path },
					required: ["path"],
				},
			},
		}),
	}

	## The path to read, or the message for the model.
	parse : Str -> Try(Str, Str)
	parse = |arguments|
		match Tool.path_in(arguments) {
			Ok(path) => Tool.check_path(path)
			Err(_) => Err("Invalid arguments for read_file. Send {\"path\": \"<file>\"}.")
		}

	## The text the model gets back.
	result : Str, Outcome -> Str
	result = |path, outcome|
		match outcome {
			Ok(text) if text.trim().is_empty() => "The file ${path} is empty."
			Ok(text) => cut_off(text)
			Err(NotFound) => "File not found: ${path}."
			Err(IsADirectory) =>
				"${path} is a directory, not a file. Use list_dir to see what is in it."
			Err(Other(message)) => "Could not read ${path}: ${message}."
		}

	## A few words for the user about how it went, like `42 lines`.
	note : Outcome -> Str
	note = |outcome|
		match outcome {
			Ok(text) if text.trim().is_empty() => "empty"
			Ok(text) => {
				count = Str.split_on(text.drop_suffix("\n"), "\n").len()
				if count > max_lines {
					"${count.to_str()} lines, ${max_lines.to_str()} sent"
				} else {
					Tool.lines(count)
				}
			}
			Err(NotFound) => "not found"
			Err(IsADirectory) => "a directory"
			Err(Other(message)) => "could not read: ${message}"
		}
}

name : Str
name = "read_file"

## Longer files are cut off, so small models keep room in their context.
max_lines : U64
max_lines = 300

## The first `max_lines` lines, and how many were left out. A final newline
## doesn't start another line.
cut_off : Str -> Str
cut_off = |text| {
	lines = Str.split_on(text.drop_suffix("\n"), "\n")
	if lines.len() <= max_lines {
		return text
	}

	kept = Str.join_with(lines.take_first(max_lines), "\n")
	"${kept}\n[Cut off: showing ${max_lines.to_str()} of ${lines.len().to_str()} lines.]"
}

# Tests

expect ReadFile.tool.definition.starts_with("{\"function\":{\"description\":\"Read a text file")

expect ReadFile.parse("{\"path\":\"src/main.roc\"}") == Ok("src/main.roc")

expect ReadFile.parse("{\"path\":\"../x\"}").is_err()

expect ReadFile.parse("{\"file\":\"a.roc\"}") == Err("The path is empty. Give a file path like src/main.roc.")

expect ReadFile.parse("not json") == Err("Invalid arguments for read_file. Send {\"path\": \"<file>\"}.")

expect ReadFile.result("a.roc", Ok("x = 1\n")) == "x = 1\n"

expect ReadFile.result("a.roc", Ok("  \n")) == "The file a.roc is empty."

expect ReadFile.result("a.roc", Err(NotFound)) == "File not found: a.roc."

expect ReadFile.result("src", Err(IsADirectory)) == "src is a directory, not a file. Use list_dir to see what is in it."

expect ReadFile.result("a.roc", Ok(Str.repeat("x\n", 300).concat("last"))) == "${Str.repeat("x\n", 300)}[Cut off: showing 300 of 301 lines.]"

# A final newline doesn't add a line to the count.
expect ReadFile.result("a.roc", Ok(Str.repeat("x\n", 300))) == Str.repeat("x\n", 300)

expect ReadFile.result("a.roc", Ok(Str.repeat("x\n", 301))).ends_with("showing 300 of 301 lines.]")

expect ReadFile.result("a.roc", Ok("a\nb")) == "a\nb"

expect ReadFile.note(Ok("a\nb\n")) == "2 lines"

expect ReadFile.note(Ok("x")) == "1 line"

expect ReadFile.note(Ok(Str.repeat("x\n", 400))) == "400 lines, 300 sent"

expect ReadFile.note(Err(NotFound)) == "not found"
