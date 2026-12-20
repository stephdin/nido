import ./ReadFile
import ../PathArg
import ../Tool

## The `edit_file` tool: its entry in `Tools.all`, the argument check, the
## edit applied to the file's text and the text for the model.
EditFile :: [].{

	## The arguments; `replace_all` may be left out.
	Args := { path : Str, old_text : Str, new_text : Str, replace_all : Bool ?? False }.{
		is_eq : _
		parser_for : _
	}

	## An edit that applies: the file's new text (in its own line endings),
	## the line of the first match and how many places change.
	Applied : { text : Str, line : U64, count : U64 }

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "change parts of files",
		verb: "edit",
		doing: "editing",
		default: Ask,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: "Replace text in a file. Copy old_text exactly from read_file, including indentation. old_text must occur once; add surrounding lines to make it unique, or set replace_all.",
				parameters: {
					type: "object",
					properties: {
						path: { type: "string", description: "File path relative to the project root." },
						old_text: { type: "string", description: "The exact text to replace." },
						new_text: { type: "string", description: "The text to put in its place." },
						replace_all: { type: "boolean", description: "Replace every occurrence, not just one." },
					},
					required: ["path", "old_text", "new_text"],
				},
			},
		}),
	}

	## The checked arguments, or the message for the model.
	parse : Str -> Try({ path : Str, old_text : Str, new_text : Str, replace_all : Bool }, Str)
	parse = |arguments| {
		args : Args
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid(arguments))
			}
		{ path: raw_path, old_text, new_text, replace_all } = args
		path = PathArg.check_writable(raw_path)?
		if old_text.is_empty() {
			return Err("old_text is empty. Use write_file to create a file.")
		}
		if old_text == new_text {
			return Err("old_text and new_text are the same; nothing to change.")
		}
		Ok({ path, old_text, new_text, replace_all })
	}

	## Apply the edit to the file as read. Line endings don't count when
	## matching; the result keeps the file's. `Err` holds the message for the model.
	apply : Str, ReadFile.Outcome, { old_text : Str, new_text : Str, replace_all : Bool } -> Try(Applied, Str)
	apply = |path, outcome, edit| {
		current =
			match outcome {
				Ok(text) => text
				Err(NotFound) => return Err("File not found: ${path}. Use write_file to create it.")
				Err(IsADirectory) => return Err("${path} is a directory. Give the path of a file.")
				Err(Other(message)) => return Err("Could not read ${path}: ${message}.")
			}
		file = lf(current)
		old = lf(edit.old_text)
		pieces = Str.split_on(file, old)
		count = pieces.len() - 1
		if count == 0 {
			return Err("old_text was not found in ${path}. Copy it exactly from read_file, including indentation.")
		}
		if count > 1 and !edit.replace_all {
			n = count.to_str()
			return Err("old_text was found ${n} times in ${path}. Add surrounding lines to pick one, or set replace_all to replace all ${n}.")
		}
		edited = Str.join_with(pieces, lf(edit.new_text))
		text = if (current.contains("\r\n")) Str.replace_each(edited, "\n", "\r\n") else edited
		before = pieces.first() ?? ""
		line = Str.split_on(before, "\n").len()
		Ok({ text, line, count })
	}

	## The text the model gets back.
	result : Str, U64, Try({}, [Other(Str)]) -> Str
	result = |path, count, outcome|
		match outcome {
			Ok({}) if count == 1 => "Edited ${path}."
			Ok({}) => "Edited ${path}: replaced ${count.to_str()} places."
			Err(Other(message)) => "Could not write ${path}: ${message}."
		}

	## A few words for the user about how it went, like `edited · 5 places`.
	note : U64, Try({}, [Other(Str)]) -> Str
	note = |count, outcome|
		match outcome {
			Ok({}) if count == 1 => "edited"
			Ok({}) => "edited · ${count.to_str()} places"
			Err(Other(message)) => "could not write: ${message}"
		}
}

name : Str
name = "edit_file"

lf : Str -> Str
lf = |text| Str.replace_each(text, "\r\n", "\n")

## JSON that stops before its end was cut off by the output limit.
invalid : Str -> Str
invalid = |arguments|
	if arguments.trim().ends_with("}") {
		"Invalid arguments for edit_file. Send {\"path\": \"<file>\", \"old_text\": \"<text>\", \"new_text\": \"<text>\"}."
	} else {
		"The arguments were cut off. Edit large parts in smaller pieces."
	}

# Tests

# An edit of `old_text` to `new_text`, once.
once = |old_text, new_text| { old_text, new_text, replace_all: False }

expect EditFile.tool.definition.starts_with("{\"function\":{\"description\":\"Replace text in a file.")

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_text\":\"y\"}") == Ok({ path: "a.roc", old_text: "x", new_text: "y", replace_all: False })

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_text\":\"y\",\"replace_all\":true}") == Ok({ path: "a.roc", old_text: "x", new_text: "y", replace_all: True })

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"\",\"new_text\":\"y\"}") == Err("old_text is empty. Use write_file to create a file.")

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_text\":\"x\"}") == Err("old_text and new_text are the same; nothing to change.")

expect EditFile.parse("{\"path\":\".git/config\",\"old_text\":\"x\",\"new_text\":\"y\"}").is_err()

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\"}") == Err("Invalid arguments for edit_file. Send {\"path\": \"<file>\", \"old_text\": \"<text>\", \"new_text\": \"<text>\"}.")

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_te") == Err("The arguments were cut off. Edit large parts in smaller pieces.")

expect EditFile.apply("a.roc", Ok("a\nb\nc\n"), once("b", "B")) == Ok({ text: "a\nB\nc\n", line: 2, count: 1 })

# Deleting: new_text may be empty.
expect EditFile.apply("a.roc", Ok("a\nb\nc\n"), once("b\n", "")) == Ok({ text: "a\nc\n", line: 2, count: 1 })

expect EditFile.apply("a.roc", Ok("a\nb\n"), once("x", "y")) == Err("old_text was not found in a.roc. Copy it exactly from read_file, including indentation.")

expect EditFile.apply("a.roc", Ok("x\nx\n"), once("x", "y")) == Err("old_text was found 2 times in a.roc. Add surrounding lines to pick one, or set replace_all to replace all 2.")

expect EditFile.apply("a.roc", Ok("x\nx\n"), { old_text: "x", new_text: "y", replace_all: True }) == Ok({ text: "y\ny\n", line: 1, count: 2 })

# A CRLF file matches text sent with \n, and stays CRLF.
expect EditFile.apply("a.roc", Ok("a\r\nb\r\nc\r\n"), once("a\nb", "A\nB\nX")) == Ok({ text: "A\r\nB\r\nX\r\nc\r\n", line: 1, count: 1 })

expect EditFile.apply("a.roc", Err(NotFound), once("x", "y")) == Err("File not found: a.roc. Use write_file to create it.")

expect EditFile.result("a.roc", 1, Ok({})) == "Edited a.roc."

expect EditFile.result("a.roc", 5, Ok({})) == "Edited a.roc: replaced 5 places."

expect EditFile.result("a.roc", 1, Err(Other("denied"))) == "Could not write a.roc: denied."

expect EditFile.note(1, Ok({})) == "edited"

expect EditFile.note(5, Ok({})) == "edited · 5 places"
