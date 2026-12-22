import ../Tool

## The `delete_path` tool: its entry in `Tools.all`, the argument check,
## what the target holds before approval, and the text for the model.
DeletePath :: [].{

	## A checked path to delete.
	Checked : { path : Str }

	## What the file port found at the path before deleting.
	Target : [
		FoundFile(Str),
		FoundFolder({ files : U64, folders : U64 }),
		Missing,
		Unreadable(Str),
	]

	## A file or folder to delete: its size, for the preview and result.
	Kind : [
		File({ lines : U64 }),
		Folder({ files : U64, folders : U64 }),
	]

	## A checked deletion, ready to ask about and run.
	Deletion : {
		path : Str,
		kind : Kind,
	}

	## What `Tools.Files.delete!` returns.
	Outcome : Try({}, [NotFound, Other(Str)])

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "delete files and folders",
		verb: "delete",
		doing: "deleting",
		default: Ask,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Delete a file, or a folder and everything under it.",
					"Use a path relative to the project root, like src/old.roc.",
					"Paths in .git and nido.conf can't be deleted.",
				]),
				parameters: {
					type: "object",
					properties: { path: Tool.file_path },
					required: ["path"],
				},
			},
		}),
	}

	## The path to delete, or the message for the model.
	parse : Str -> Try(Checked, Str)
	parse = |arguments| {
		invalid = "Invalid arguments for delete_path. Send {\"path\": \"<path>\"}."
		args : { path : Str }
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid)
			}
		path = Tool.check_writable(args.path)?
		Ok({
			path,
		})
	}

	## The deletion once the target is known. `Err` holds the message for the model.
	prepare : Checked, Target -> Try(Deletion, Str)
	prepare = |checked, target|
		match target {
			FoundFile(text) => {
				lines = line_count(text)
				Ok({
					path: checked.path,
					kind: File({
						lines,
					}),
				})
			}
			FoundFolder({ files, folders }) =>
				Ok({ path: checked.path, kind: Folder({ files, folders }) })
			Missing => Err("Path not found: ${checked.path}.")
			Unreadable(message) => Err("Could not delete ${checked.path}: ${message}.")
		}

	## A file target with its text, for `prepare`.
	file_target : Str -> Target
	file_target = |text| FoundFile(text)

	## A folder target with its direct file and folder counts, for `prepare`.
	folder_target : U64, U64 -> Target
	folder_target = |files, folders| FoundFolder({ files, folders })

	## A missing target, for `prepare`.
	missing_target : Target
	missing_target = Missing

	## A target that could not be checked, for `prepare`.
	unreadable_target : Str -> Target
	unreadable_target = |message| Unreadable(message)

	## The path as shown to the user: folders get a trailing `/`.
	shown_path : Deletion -> Str
	shown_path = |deletion|
		match deletion.kind {
			File(_) => deletion.path
			Folder(_) =>
				if deletion.path.ends_with("/") {
					deletion.path
				} else {
					"${deletion.path}/"
				}
		}

	## `40 lines` or `12 files, 3 folders`: for the preview.
	size : Deletion -> Str
	size = |deletion|
		match deletion.kind {
			File({ lines }) => Tool.lines(lines)
			Folder({ files, folders }) => "${count_files(files)}, ${count_folders(folders)}"
		}

	## The text the model gets back.
	result : Deletion, Outcome -> Str
	result = |deletion, outcome|
		match outcome {
			Ok({}) =>
				match deletion.kind {
					File(_) => "Deleted ${deletion.path}."
					Folder(_) => "Deleted ${shown_path(deletion)} (${size(deletion)})."
				}
			Err(NotFound) => "Path not found: ${deletion.path}."
			Err(Other(message)) => "Could not delete ${deletion.path}: ${message}."
		}

	## A few words for the user about how it went.
	note : Deletion, Outcome -> Str
	note = |_deletion, outcome|
		match outcome {
			Ok({}) => "deleted"
			Err(NotFound) => "not found"
			Err(Other(message)) => "could not delete: ${message}"
		}
}

name : Str
name = "delete_path"

count_files : U64 -> Str
count_files = |n| if (n == 1) "1 file" else "${n.to_str()} files"

count_folders : U64 -> Str
count_folders = |n| if (n == 1) "1 folder" else "${n.to_str()} folders"

## Lines in a text; a final newline doesn't start another one.
line_count : Str -> U64
line_count = |text|
	if text.is_empty() {
		0
	} else {
		parts = Str.split_on(text, "\n").len()
		if (text.ends_with("\n")) parts - 1 else parts
	}

# Tests

deletion = |path, kind| { path, kind }

expect DeletePath.tool.definition.starts_with("{\"function\":{\"description\":\"Delete a file")

expect DeletePath.parse("{\"path\":\"src/old.roc\"}") == Ok({ path: "src/old.roc" })

expect DeletePath.parse("{\"path\":\".\"}").is_err()

expect DeletePath.parse("{\"path\":\"src\"}") == Ok({ path: "src" })

expect DeletePath.parse("{\"path\":\".git/config\"}").is_err()

expect DeletePath.parse("{\"path\":\"nido.conf\"}").is_err()

expect DeletePath.parse("{\"path\":\"../x\"}").is_err()

expect DeletePath.parse("not json") == Err("Invalid arguments for delete_path. Send {\"path\": \"<path>\"}.")

expect DeletePath.prepare({ path: "a.roc" }, FoundFile("x = 1\ny = 2\n")) == Ok(deletion("a.roc", File({ lines: 2 })))

expect DeletePath.prepare({ path: "a.roc" }, FoundFile("")) == Ok(deletion("a.roc", File({ lines: 0 })))

expect DeletePath.prepare({ path: "src/old" }, FoundFolder({ files: 12, folders: 3 })) == Ok(deletion("src/old", Folder({ files: 12, folders: 3 })))

expect DeletePath.prepare({ path: "a.roc" }, Missing) == Err("Path not found: a.roc.")

expect DeletePath.prepare({ path: "a.roc" }, Unreadable("denied")) == Err("Could not delete a.roc: denied.")

expect DeletePath.shown_path(deletion("a.roc", File({ lines: 1 }))) == "a.roc"

expect DeletePath.shown_path(deletion("src/old", Folder({ files: 1, folders: 0 }))) == "src/old/"

expect DeletePath.shown_path(deletion("src/old/", Folder({ files: 1, folders: 0 }))) == "src/old/"

expect DeletePath.size(deletion("a.roc", File({ lines: 40 }))) == "40 lines"

expect DeletePath.size(deletion("a.roc", File({ lines: 1 }))) == "1 line"

expect DeletePath.size(deletion("src/old", Folder({ files: 12, folders: 3 }))) == "12 files, 3 folders"

expect DeletePath.size(deletion("src/old", Folder({ files: 1, folders: 1 }))) == "1 file, 1 folder"

expect DeletePath.result(deletion("a.roc", File({ lines: 40 })), Ok({})) == "Deleted a.roc."

expect DeletePath.result(deletion("src/old", Folder({ files: 12, folders: 3 })), Ok({})) == "Deleted src/old/ (12 files, 3 folders)."

expect DeletePath.result(deletion("a.roc", File({ lines: 1 })), Err(NotFound)) == "Path not found: a.roc."

expect DeletePath.result(deletion("a.roc", File({ lines: 1 })), Err(Other("denied"))) == "Could not delete a.roc: denied."

expect DeletePath.note(deletion("a.roc", File({ lines: 1 })), Ok({})) == "deleted"

expect DeletePath.note(deletion("a.roc", File({ lines: 1 })), Err(Other("denied"))) == "could not delete: denied"

expect line_count("") == 0

expect line_count("a") == 1

expect line_count("a\nb\n") == 2

expect line_count("a\r\nb") == 2
