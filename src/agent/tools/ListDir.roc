import ../Tool

## The `list_dir` tool: its entry in `Tools.all`, the argument check and
## the text for the model.
ListDir :: [].{

	## One entry of a directory: its name (no folder) and its kind.
	Entry : { name : Str, is_dir : Bool }

	## What `Tools.Files.list_dir!` returns.
	Outcome : Try(List(Entry), [NotFound, NotADirectory, Other(Str)])

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "list folders",
		verb: "list",
		doing: "listing",
		default: Allow,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"List the files and folders in a project directory.",
					"Use . for the project root.",
				]),
				parameters: {
					type: "object",
					properties: { path: dir_path },
					required: ["path"],
				},
			},
		}),
	}

	## The directory to list (`.` if none is given), or the message for the model.
	parse : Str -> Try(Str, Str)
	parse = |arguments|
		match Tool.path_in(arguments) {
			Ok(path) if path.trim().is_empty() => Ok(".")
			Ok(path) => Tool.check_path(path)
			Err(_) => Err("Invalid arguments for list_dir. Send {\"path\": \"<directory>\"}.")
		}

	## The text the model gets back: folders first (ending in /), then files,
	## one path per line, ready to pass to read_file or list_dir.
	result : Str, Outcome -> Str
	result = |path, outcome|
		match outcome {
			Ok([]) => "The directory ${path} is empty."
			Ok(entries) => {
				prefix = dir_prefix(path)
				dirs = entries.keep_if(|e| e.is_dir).map(|e| "${prefix}${e.name}/")
				files = entries.keep_if(|e| !e.is_dir).map(|e| "${prefix}${e.name}")
				lines = dirs.concat(files)

				kept = Str.join_with(lines.take_first(max_entries), "\n")
				if lines.len() <= max_entries {
					kept
				} else {
					shown = max_entries.to_str()
					"${kept}\n[Cut off: showing ${shown} of ${lines.len().to_str()} entries.]"
				}
			}
			Err(NotFound) => "Directory not found: ${path}."
			Err(NotADirectory) => "${path} is a file, not a directory. Use read_file to read it."
			Err(Other(message)) => "Could not list ${path}: ${message}."
		}

	## A few words for the user about how it went, like `9 entries`.
	note : Outcome -> Str
	note = |outcome|
		match outcome {
			Ok([]) => "empty"
			Ok([_]) => "1 entry"
			Ok(entries) => "${entries.len().to_str()} entries"
			Err(NotFound) => "not found"
			Err(NotADirectory) => "a file"
			Err(Other(message)) => "could not list: ${message}"
		}
}

name : Str
name = "list_dir"

dir_path : { type : Str, description : Str }
dir_path = Tool.string("Directory path relative to the project root, like . or src.")

## Longer listings are cut off.
max_entries : U64
max_entries = 200

## What goes before each name: nothing for the root, else `path/`.
dir_prefix : Str -> Str
dir_prefix = |path| {
	normalized = Str.replace_each(path, "\\", "/")
	if normalized == "." or normalized == "./" {
		return ""
	}
	if (normalized.ends_with("/")) normalized else "${normalized}/"
}

# Tests

expect ListDir.parse("{\"path\":\"src\"}") == Ok("src")

expect ListDir.parse("{}") == Ok(".")

expect ListDir.parse("{\"path\":\"..\"}").is_err()

expect ListDir.parse("not json") == Err("Invalid arguments for list_dir. Send {\"path\": \"<directory>\"}.")

expect ListDir.result(".", Ok([{ name: "nido.conf", is_dir: False }, { name: "src", is_dir: True }])) == "src/\nnido.conf"

expect ListDir.result("src\\cli", Ok([{ name: "View.roc", is_dir: False }])) == "src/cli/View.roc"

expect ListDir.result("src/", Ok([{ name: "cli", is_dir: True }])) == "src/cli/"

expect ListDir.result("src", Ok([])) == "The directory src is empty."

expect ListDir.result("x", Err(NotFound)) == "Directory not found: x."

expect ListDir.note(Ok([{ name: "a", is_dir: False }, { name: "b", is_dir: True }])) == "2 entries"

expect ListDir.note(Ok([])) == "empty"

expect ListDir.result("a.roc", Err(NotADirectory)) == "a.roc is a file, not a directory. Use read_file to read it."
