import ../llm/Chat

## The tools nido offers the model. Everything here is pure except `run!`,
## which reads files through the `Files` port.
Tools :: [].{

	## The port for file access. Paths are relative to the project root.
	Files : {
		read_file! : Str => Try(Str, [NotFound, IsADirectory, Other(Str)]),
		list_dir! : Str => Try(List(Entry), [NotFound, NotADirectory, Other(Str)]),
	}

	## One entry of a directory listing: its name (no folder) and its kind.
	Entry : { name : Str, is_dir : Bool }

	## What a valid tool call asks for.
	Action : [ReadFile(Str), ListDir(Str)]

	## The arguments both tools take. A missing path decodes as "".
	PathArgs := { path : Str ?? "" }.{
		is_eq : _
		parser_for : _
	}

	## Longer files are cut off, so small models keep room in their context.
	max_lines : U64
	max_lines = 300

	## Longer listings are cut off too.
	max_entries : U64
	max_entries = 200

	## The tool definitions for the request, as a JSON array.
	definitions : Str
	definitions = {
		read_file = {
			type: "function",
			function: {
				name: "read_file",
				description: "Read a text file from the project. Use a path relative to the project root, like src/main.roc.",
				parameters: {
					type: "object",
					properties: { path: { type: "string", description: "File path relative to the project root." } },
					required: ["path"],
				},
			},
		}
		list_dir = {
			type: "function",
			function: {
				name: "list_dir",
				description: "List the files and folders in a project directory. Use . for the project root.",
				parameters: {
					type: "object",
					properties: { path: { type: "string", description: "Directory path relative to the project root, like . or src." } },
					required: ["path"],
				},
			},
		}
		"[${Json.to_str(read_file)},${Json.to_str(list_dir)}]"
	}

	## Run one tool call and return the text the model gets back.
	run! : Files, Chat.ToolCall => Str
	run! = |files, call|
		match prepare(call) {
			Err(message) => message
			Ok(ReadFile(path)) => read_file_result(path, (files.read_file!)(path))
			Ok(ListDir(path)) => list_dir_result(path, (files.list_dir!)(path))
		}

	## Check a tool call. `Err` holds the message for the model.
	prepare : Chat.ToolCall -> Try(Action, Str)
	prepare = |call| {
		args : Try(PathArgs, [InvalidJson(Str)])
		args = Json.parse(call.arguments)
		match (call.name, args) {
			("read_file", Ok(a)) => check_path(a.path).map_ok(|valid| ReadFile(valid))
			("read_file", Err(_)) => Err("Invalid arguments for read_file. Send {\"path\": \"<file>\"}.")
			("list_dir", Ok(a)) => {
				path = if (a.path.trim().is_empty()) "." else a.path
				check_path(path).map_ok(|valid| ListDir(valid))
			}
			("list_dir", Err(_)) => Err("Invalid arguments for list_dir. Send {\"path\": \"<directory>\"}.")
			(name, _) => Err("Unknown tool: ${name}. Available tools: read_file, list_dir.")
		}
	}

	## What the user sees for a call: the tool name and what it works on (the
	## path), or the raw arguments if they can't be decoded. View turns it into text.
	summary : Chat.ToolCall -> { tool : Str, detail : Str }
	summary = |call| {
		args : Try(PathArgs, [InvalidJson(Str)])
		args = Json.parse(call.arguments)
		detail =
			match (call.name, args) {
				("list_dir", Ok(a)) if a.path.trim().is_empty() => "."
				(_, Ok(a)) => a.path
				_ => call.arguments
			}
		{ tool: call.name, detail }
	}

	## The text the model gets for reading `path`.
	read_file_result : Str, Try(Str, [NotFound, IsADirectory, Other(Str)]) -> Str
	read_file_result = |path, result|
		match result {
			Ok(text) if text.trim().is_empty() => "The file ${path} is empty."
			Ok(text) => cut_off(text)
			Err(NotFound) => "File not found: ${path}."
			Err(IsADirectory) => "${path} is a directory, not a file. Use list_dir to see what is in it."
			Err(Other(message)) => "Could not read ${path}: ${message}."
		}

	## The text the model gets for listing `path`: folders first (ending in /),
	## then files, one path per line, ready to pass to read_file or list_dir.
	list_dir_result : Str, Try(List(Entry), [NotFound, NotADirectory, Other(Str)]) -> Str
	list_dir_result = |path, result|
		match result {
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
					"${kept}\n[Cut off: showing ${max_entries.to_str()} of ${lines.len().to_str()} entries.]"
				}
			}
			Err(NotFound) => "Directory not found: ${path}."
			Err(NotADirectory) => "${path} is a file, not a directory. Use read_file to read it."
			Err(Other(message)) => "Could not list ${path}: ${message}."
		}

	## Keep the first `max_lines` lines and say how many were left out.
	cut_off : Str -> Str
	cut_off = |text| {
		lines = Str.split_on(text, "\n")
		if lines.len() <= max_lines {
			return text
		}
		kept = Str.join_with(lines.take_first(max_lines), "\n")
		"${kept}\n[Cut off: showing ${max_lines.to_str()} of ${lines.len().to_str()} lines.]"
	}
}

## What goes before each entry name: nothing for the root, else `path/`.
dir_prefix : Str -> Str
dir_prefix = |path| {
	normalized = Str.replace_each(path, "\\", "/")
	if normalized == "." or normalized == "./" {
		return ""
	}
	if (normalized.ends_with("/")) normalized else "${normalized}/"
}

## Only paths inside the project: no absolute paths, no drive letters, no `..`.
check_path : Str -> Try(Str, Str)
check_path = |path| {
	trimmed = path.trim()
	if trimmed.is_empty() {
		return Err("The path is empty. Give a file path like src/main.roc.")
	}
	segments = Str.split_on(Str.replace_each(trimmed, "\\", "/"), "/")
	absolute = trimmed.starts_with("/") or trimmed.starts_with("\\") or trimmed.starts_with("~") or trimmed.contains(":")
	if absolute or segments.contains("..") {
		return Err("Path not allowed: ${trimmed}. Use a path inside the project, like src/main.roc.")
	}
	Ok(trimmed)
}

call = |name, arguments| { id: "c1", name, arguments }

expect Tools.prepare(call("read_file", "{\"path\":\"src/main.roc\"}")) == Ok(ReadFile("src/main.roc"))

expect Tools.prepare(call("read_file", "{\"path\":\" src\\\\cli\\\\View.roc \"}")) == Ok(ReadFile("src\\cli\\View.roc"))

expect Tools.prepare(call("read_file", "{\"path\":\"../secret.txt\"}")) == Err("Path not allowed: ../secret.txt. Use a path inside the project, like src/main.roc.")

expect Tools.prepare(call("read_file", "{\"path\":\"src\\\\..\\\\..\\\\x\"}")).is_err()

expect Tools.prepare(call("read_file", "{\"path\":\"/etc/passwd\"}")).is_err()

expect Tools.prepare(call("read_file", "{\"path\":\"C:/Windows/win.ini\"}")).is_err()

expect Tools.prepare(call("read_file", "{\"path\":\"\"}")) == Err("The path is empty. Give a file path like src/main.roc.")

expect Tools.prepare(call("read_file", "{\"file\":\"a.roc\"}")) == Err("The path is empty. Give a file path like src/main.roc.")

expect Tools.prepare(call("delete_all", "{}")) == Err("Unknown tool: delete_all. Available tools: read_file, list_dir.")

expect Tools.prepare(call("list_dir", "{\"path\":\"src\"}")) == Ok(ListDir("src"))

expect Tools.prepare(call("list_dir", "{}")) == Ok(ListDir("."))

expect Tools.prepare(call("list_dir", "{\"path\":\"..\"}")).is_err()

expect Tools.prepare(call("list_dir", "not json")) == Err("Invalid arguments for list_dir. Send {\"path\": \"<directory>\"}.")

expect Tools.list_dir_result(".", Ok([{ name: "nido.json", is_dir: False }, { name: "src", is_dir: True }])) == "src/\nnido.json"

expect Tools.list_dir_result("src\\cli", Ok([{ name: "View.roc", is_dir: False }])) == "src/cli/View.roc"

expect Tools.list_dir_result("src/", Ok([{ name: "cli", is_dir: True }])) == "src/cli/"

expect Tools.list_dir_result("src", Ok([])) == "The directory src is empty."

expect Tools.list_dir_result("x", Err(NotFound)) == "Directory not found: x."

expect Tools.list_dir_result("a.roc", Err(NotADirectory)) == "a.roc is a file, not a directory. Use read_file to read it."

expect Tools.summary(call("list_dir", "{}")) == { tool: "list_dir", detail: "." }

expect Tools.summary(call("list_dir", "{\"path\":\"src\"}")) == { tool: "list_dir", detail: "src" }

expect Tools.read_file_result("a.roc", Ok("x = 1\n")) == "x = 1\n"

expect Tools.read_file_result("a.roc", Ok("  \n")) == "The file a.roc is empty."

expect Tools.read_file_result("a.roc", Err(NotFound)) == "File not found: a.roc."

expect Tools.read_file_result("src", Err(IsADirectory)) == "src is a directory, not a file. Use list_dir to see what is in it."

expect {
	text = Str.repeat("x\n", 300).concat("last")
	Tools.cut_off(text) == "${Str.repeat("x\n", 299)}x\n[Cut off: showing 300 of 301 lines.]"
}

expect Tools.cut_off("a\nb") == "a\nb"

expect Tools.definitions.starts_with("[{\"function\":{\"description\":\"Read a text file")

expect Tools.summary(call("read_file", "{\"path\":\"src/main.roc\"}")) == { tool: "read_file", detail: "src/main.roc" }

expect Tools.summary(call("read_file", "{\"path\":\"../x\"}")) == { tool: "read_file", detail: "../x" }

expect Tools.summary(call("read_file", "not json")) == { tool: "read_file", detail: "not json" }
