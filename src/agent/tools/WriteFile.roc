import ./ReadFile
import ../Tool

## The `write_file` tool: its entry in `Tools.all`, the argument check, the
## file as it is before and after, and the text for the model.
WriteFile :: [].{

	## The file the write would replace. `crlf`: it has Windows line endings,
	## which the write keeps.
	Existing : [New, Replaces({ lines : U64, crlf : Bool })]

	## What `Tools.Files.write_file!` returns.
	Outcome : Try({}, [Other(Str)])

	## A checked write, ready to ask about and run.
	Write : {
		path : Str,
		content : Str,
		lines : U64,
		existing : Existing,
	}

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "create or replace files",
		verb: "write",
		doing: "writing",
		default: Ask,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Create a file, or replace a whole file.",
					"Give the complete content.",
					"Use edit_file to change part of a file.",
					"Use a path relative to the project root, like src/main.roc.",
				]),
				parameters: {
					type: "object",
					properties: {
						path: Tool.file_path,
						content: Tool.string("The complete content of the file."),
					},
					required: ["path", "content"],
				},
			},
		}),
	}

	## The path and content to write, or the message for the model.
	parse : Str -> Try({ path : Str, content : Str }, Str)
	parse = |arguments| {
		args : { path : Str, content : Str }
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid(arguments))
			}
		path = Tool.check_writable(args.path)?
		Ok({ path, content: args.content })
	}

	## The write, once the file is read. `Err` holds the message for the model.
	prepare : { path : Str, content : Str }, ReadFile.Outcome -> Try(Write, Str)
	prepare = |args, outcome| {
		file = existing(args.path, outcome)?
		Ok({
			path: args.path,
			content: args.content,
			lines: line_count(args.content),
			existing: file,
		})
	}

	## The text to write: the content with the line endings of the file it
	## replaces. New files get `\n`.
	text : Write -> Str
	text = |write| line_endings(write.content, write.existing)

	## The text the model gets back.
	result : Write, Outcome -> Str
	result = |write, outcome|
		match (outcome, write.existing) {
			(Ok({}), New) => "Created ${write.path} (${Tool.lines(write.lines)})."
			(Ok({}), Replaces(_)) => "Wrote ${write.path} (${Tool.lines(write.lines)})."
			(Err(Other(message)), _) => "Could not write ${write.path}: ${message}."
		}

	## A few words for the user about how it went, like `created · 12 lines`.
	note : Write, Outcome -> Str
	note = |write, outcome|
		match (outcome, write.existing) {
			(Ok({}), New) => "created · ${Tool.lines(write.lines)}"
			(Ok({}), Replaces(_)) => "replaced · ${Tool.lines(write.lines)}"
			(Err(Other(message)), _) => "could not write: ${message}"
		}
}

name : Str
name = "write_file"

## JSON that stops before its end was cut off by the output limit.
invalid : Str -> Str
invalid = |arguments|
	if arguments.trim().ends_with("}") {
		"Invalid arguments for write_file. Send {\"path\": \"<file>\", \"content\": \"<text>\"}."
	} else {
		"The arguments were cut off. Write large files in smaller parts."
	}

## What the file is now, read before asking. `Err` holds the message for the model.
existing : Str, ReadFile.Outcome -> Try(Existing, Str)
existing = |path, outcome|
	match outcome {
		Ok(current) => Ok(Replaces({ lines: line_count(current), crlf: current.contains("\r\n") }))
		Err(NotFound) => Ok(New)
		Err(IsADirectory) => Err("${path} is a directory. Give the path of a file.")
		Err(Other(message)) => Err("Could not read ${path} before writing it: ${message}.")
	}

## The content with the line endings of the file it replaces.
line_endings : Str, Existing -> Str
line_endings = |content, existing_file| {
	lf = Str.replace_each(content, "\r\n", "\n")
	match existing_file {
		Replaces(file) if file.crlf => Str.replace_each(lf, "\n", "\r\n")
		_ => lf
	}
}

## Lines in a text; a final newline doesn't start another one.
line_count : Str -> U64
line_count = |content|
	if content.is_empty() {
		0
	} else {
		parts = Str.split_on(content, "\n").len()
		if (content.ends_with("\n")) parts - 1 else parts
	}

# Tests

# A write of `lines` lines to a.roc.
write = |lines, existing_file| { path: "a.roc", content: "", lines, existing: existing_file }

expect WriteFile.tool.definition.starts_with("{\"function\":{\"description\":\"Create a file")

expect WriteFile.parse("{\"path\":\"a.roc\",\"content\":\"x\"}") == Ok({ path: "a.roc", content: "x" })

expect WriteFile.parse("{\"path\":\"nido.conf\",\"content\":\"x\"}") == Err("Path not allowed: nido.conf is nido's own configuration.")

expect WriteFile.parse("{\"path\":\"a.roc\"}") == Err("Invalid arguments for write_file. Send {\"path\": \"<file>\", \"content\": \"<text>\"}.")

expect WriteFile.parse("{\"path\":\"a.roc\",\"content\":\"line 1\\nline") == Err("The arguments were cut off. Write large files in smaller parts.")

expect existing("a.roc", Err(NotFound)) == Ok(New)

expect existing("a.roc", Ok("a\r\nb\r\n")) == Ok(Replaces({ lines: 2, crlf: True }))

expect existing("a.roc", Ok("a\nb")) == Ok(Replaces({ lines: 2, crlf: False }))

expect existing("src", Err(IsADirectory)) == Err("src is a directory. Give the path of a file.")

expect line_endings("a\nb\n", Replaces({ lines: 1, crlf: True })) == "a\r\nb\r\n"

# Already CRLF in the content: not doubled.
expect line_endings("a\r\nb", Replaces({ lines: 1, crlf: True })) == "a\r\nb"

expect line_endings("a\r\nb", New) == "a\nb"

expect line_endings("a\nb", Replaces({ lines: 1, crlf: False })) == "a\nb"

expect line_count("") == 0

expect line_count("a") == 1

expect line_count("a\nb\n") == 2

expect line_count("a\n\n") == 2

expect WriteFile.result(write(12, New), Ok({})) == "Created a.roc (12 lines)."

expect WriteFile.result(write(1, Replaces({ lines: 40, crlf: False })), Ok({})) == "Wrote a.roc (1 line)."

expect WriteFile.result(write(1, New), Err(Other("access denied"))) == "Could not write a.roc: access denied."

expect WriteFile.note(write(12, New), Ok({})) == "created · 12 lines"

expect WriteFile.note(write(1, Replaces({ lines: 40, crlf: False })), Ok({})) == "replaced · 1 line"

expect WriteFile.note(write(1, New), Err(Other("access denied"))) == "could not write: access denied"

expect WriteFile.prepare({ path: "a.roc", content: "x\n" }, Err(NotFound)) == Ok({ path: "a.roc", content: "x\n", lines: 1, existing: New })
