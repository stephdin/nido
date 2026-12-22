import ../Tool

## The `move_path` tool: its entry in `Tools.all`, the argument check, the
## path check before approval and the text for the model.
MovePath :: [].{

	## A checked move: the existing path and the new path.
	Checked : {
		from : Str,
		to : Str,
	}

	## Whether a path the port looked up existed.
	Presence : [Missing, Present, Failed(Str)]

	## What `Tools.Files.move!` returns.
	Outcome : Try({}, [NotFound, Exists, Other(Str)])

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "move or rename files",
		verb: "move",
		doing: "moving",
		default: Ask,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Move or rename a file or folder.",
					"Give from and to paths relative to the project root, like src/a.roc.",
					"to must not exist yet; missing folders in to are created.",
					"A folder can't move inside itself.",
				]),
				parameters: {
					type: "object",
					properties: {
						from: Tool.file_path,
						to: Tool.file_path,
					},
					required: ["from", "to"],
				},
			},
		}),
	}

	## The paths to move, or the message for the model.
	parse : Str -> Try(Checked, Str)
	parse = |arguments| {
		fields = "\"from\": \"<path>\", \"to\": \"<path>\""
		invalid = "Invalid arguments for move_path. Send {${fields}}."
		args : { from : Str, to : Str }
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid)
			}
		from = Tool.check_writable(args.from)?
		to = Tool.check_writable(args.to)?
		Ok({ from, to })
	}

	## Whether a walked path existed, for `prepare`.
	presence : Try(List(Str), [NotFound, Other(Str)]) -> Presence
	presence = |walked|
		match walked {
			Ok(_) => Present
			Err(NotFound) => Missing
			Err(Other(message)) => Failed(message)
		}

	## The move once both paths are looked up. `Err` holds the message for the model.
	prepare : Checked, Presence, Presence -> Try(Checked, Str)
	prepare = |checked, from_status, to_status|
		match from_status {
			Present => {
				if inside_self(checked.from, checked.to) {
					return Err("Cannot move ${checked.from} inside itself.")
				}
				match to_status {
					Missing => Ok(checked)
					Present => Err("Path already exists: ${checked.to}. Choose a new path.")
					Failed(message) =>
						Err("Could not move ${checked.from} to ${checked.to}: ${message}.")
				}
			}
			Missing => Err("Path not found: ${checked.from}.")
			Failed(message) => Err("Could not move ${checked.from} to ${checked.to}: ${message}.")
		}

	## The text the model gets back.
	result : Checked, Outcome -> Str
	result = |move, outcome|
		match outcome {
			Ok({}) => "Moved ${move.from} to ${move.to}."
			Err(NotFound) => "Path not found: ${move.from}."
			Err(Exists) => "Path already exists: ${move.to}. Choose a new path."
			Err(Other(message)) => "Could not move ${move.from} to ${move.to}: ${message}."
		}

	## A few words for the user about how it went.
	note : Checked, Outcome -> Str
	note = |_move, outcome|
		match outcome {
			Ok({}) => "moved"
			Err(NotFound) => "not found"
			Err(Exists) => "already exists"
			Err(Other(message)) => "could not move: ${message}"
		}
}

name : Str
name = "move_path"

## Whether `to` is a path inside `from`, after dropping empty and `.` segments.
inside_self : Str, Str -> Bool
inside_self = |from, to| {
	prefix = segments_of(from)
	target = segments_of(to)
	if prefix.is_empty() or target.len() <= prefix.len() {
		False
	} else {
		target.take_first(prefix.len()) == prefix
	}
}

segments_of : Str -> List(Str)
segments_of = |path|
	Str.split_on(Str.replace_each(path, "\\", "/"), "/")
		.keep_if(|segment| segment != "" and segment != ".")

# Tests

move = |from, to| { from, to }

expect MovePath.tool.definition.starts_with("{\"function\":{\"description\":\"Move or rename a file")

expect MovePath.parse("{\"from\":\"src/a.roc\",\"to\":\"src/b.roc\"}") == Ok(move("src/a.roc", "src/b.roc"))

expect MovePath.parse("{\"from\":\".\",\"to\":\"b.roc\"}").is_err()

expect MovePath.parse("{\"from\":\"src/a.roc\",\"to\":\".\"}").is_err()

expect MovePath.parse("{\"from\":\".git/config\",\"to\":\"b\"}").is_err()

expect MovePath.parse("{\"from\":\"a\",\"to\":\"nido.conf\"}").is_err()

expect MovePath.parse("{\"from\":\"../a\",\"to\":\"b\"}").is_err()

expect MovePath.parse("not json") == Err("Invalid arguments for move_path. Send {\"from\": \"<path>\", \"to\": \"<path>\"}.")

expect MovePath.prepare(move("a.roc", "b.roc"), Present, Missing) == Ok(move("a.roc", "b.roc"))

expect MovePath.prepare(move("a.roc", "b.roc"), Missing, Missing) == Err("Path not found: a.roc.")

expect MovePath.prepare(move("a.roc", "b.roc"), Present, Present) == Err("Path already exists: b.roc. Choose a new path.")

expect MovePath.prepare(move("a.roc", "b.roc"), Failed("denied"), Missing) == Err("Could not move a.roc to b.roc: denied.")

expect MovePath.prepare(move("a.roc", "b.roc"), Present, Failed("denied")) == Err("Could not move a.roc to b.roc: denied.")

# A folder cannot move inside itself.
expect MovePath.prepare(move("src/old", "src/old/new"), Present, Missing) == Err("Cannot move src/old inside itself.")

expect MovePath.prepare(move("src/old", "src/old"), Present, Present) == Err("Path already exists: src/old. Choose a new path.")

expect MovePath.prepare(move("src/old", "src/old2/new"), Present, Missing) == Ok(move("src/old", "src/old2/new"))

expect MovePath.result(move("src/a.roc", "src/b.roc"), Ok({})) == "Moved src/a.roc to src/b.roc."

expect MovePath.result(move("src/a.roc", "src/b.roc"), Err(NotFound)) == "Path not found: src/a.roc."

expect MovePath.result(move("src/a.roc", "src/b.roc"), Err(Exists)) == "Path already exists: src/b.roc. Choose a new path."

expect MovePath.result(move("src/a.roc", "src/b.roc"), Err(Other("denied"))) == "Could not move src/a.roc to src/b.roc: denied."

expect MovePath.note(move("src/a.roc", "src/b.roc"), Ok({})) == "moved"

expect MovePath.note(move("src/a.roc", "src/b.roc"), Err(Exists)) == "already exists"

expect MovePath.note(move("src/a.roc", "src/b.roc"), Err(Other("denied"))) == "could not move: denied"

expect inside_self("src", "src/sub")

expect !inside_self("src", "src")

expect !inside_self("src", "src2/sub")

expect inside_self("./src/", "src\\cli\\a.roc")
