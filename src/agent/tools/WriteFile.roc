import ./ReadFile
import ../PathArg
import ../Tool

## The `write_file` tool: its entry in `Tools.all`, the argument check, the
## file as it is before and after, and the text for the model.
WriteFile :: [].{

	## The file the write would replace. `crlf`: it has Windows line endings, which the write keeps.
	Existing : [New, Replaces({ lines : U64, crlf : Bool })]

	## What `Tools.Files.write_file!` returns.
	Outcome : Try({}, [Other(Str)])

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
				description: "Create a file, or replace a whole file. Give the complete content. Use edit_file to change part of a file. Use a path relative to the project root, like src/main.roc.",
				parameters: {
					type: "object",
					properties: {
						path: { type: "string", description: "File path relative to the project root." },
						content: { type: "string", description: "The complete content of the file." },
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
		path = PathArg.check_writable(args.path)?
		Ok({ path, content: args.content })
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

	## The text to write: the content with the line endings of the file it
	## replaces. New files get `\n`.
	text : Str, Existing -> Str
	text = |content, existing_file| {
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

	## The text the model gets back.
	result : Str, U64, Existing, Outcome -> Str
	result = |path, lines, existing_file, outcome|
		match (outcome, existing_file) {
			(Ok({}), New) => "Created ${path} (${lines_text(lines)})."
			(Ok({}), Replaces(_)) => "Wrote ${path} (${lines_text(lines)})."
			(Err(Other(message)), _) => "Could not write ${path}: ${message}."
		}

	## A few words for the user about how it went, like `created · 12 lines`.
	note : U64, Existing, Outcome -> Str
	note = |lines, existing_file, outcome|
		match (outcome, existing_file) {
			(Ok({}), New) => "created · ${lines_text(lines)}"
			(Ok({}), Replaces(_)) => "replaced · ${lines_text(lines)}"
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

lines_text : U64 -> Str
lines_text = |n| if (n == 1) "1 line" else "${n.to_str()} lines"

# Tests

expect WriteFile.tool.definition.starts_with("{\"function\":{\"description\":\"Create a file")

expect WriteFile.parse("{\"path\":\"a.roc\",\"content\":\"x\"}") == Ok({ path: "a.roc", content: "x" })

expect WriteFile.parse("{\"path\":\"nido.conf\",\"content\":\"x\"}") == Err("Path not allowed: nido.conf is nido's own configuration.")

expect WriteFile.parse("{\"path\":\"a.roc\"}") == Err("Invalid arguments for write_file. Send {\"path\": \"<file>\", \"content\": \"<text>\"}.")

expect WriteFile.parse("{\"path\":\"a.roc\",\"content\":\"line 1\\nline") == Err("The arguments were cut off. Write large files in smaller parts.")

expect WriteFile.existing("a.roc", Err(NotFound)) == Ok(New)

expect WriteFile.existing("a.roc", Ok("a\r\nb\r\n")) == Ok(Replaces({ lines: 2, crlf: True }))

expect WriteFile.existing("a.roc", Ok("a\nb")) == Ok(Replaces({ lines: 2, crlf: False }))

expect WriteFile.existing("src", Err(IsADirectory)) == Err("src is a directory. Give the path of a file.")

expect WriteFile.text("a\nb\n", Replaces({ lines: 1, crlf: True })) == "a\r\nb\r\n"

# Already CRLF in the content: not doubled.
expect WriteFile.text("a\r\nb", Replaces({ lines: 1, crlf: True })) == "a\r\nb"

expect WriteFile.text("a\r\nb", New) == "a\nb"

expect WriteFile.text("a\nb", Replaces({ lines: 1, crlf: False })) == "a\nb"

expect WriteFile.line_count("") == 0

expect WriteFile.line_count("a") == 1

expect WriteFile.line_count("a\nb\n") == 2

expect WriteFile.line_count("a\n\n") == 2

expect WriteFile.result("a.roc", 12, New, Ok({})) == "Created a.roc (12 lines)."

expect WriteFile.result("a.roc", 1, Replaces({ lines: 40, crlf: False }), Ok({})) == "Wrote a.roc (1 line)."

expect WriteFile.result("a.roc", 1, New, Err(Other("access denied"))) == "Could not write a.roc: access denied."

expect WriteFile.note(12, New, Ok({})) == "created · 12 lines"

expect WriteFile.note(1, Replaces({ lines: 40, crlf: False }), Ok({})) == "replaced · 1 line"

expect WriteFile.note(1, New, Err(Other("access denied"))) == "could not write: access denied"
