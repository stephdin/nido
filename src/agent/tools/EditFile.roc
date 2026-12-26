import ./ReadFile
import ./WriteFile
import ../Tool

## The `edit_file` tool: its entry in `Tools.all`, the argument check, the
## edit applied to the file's text and the text for the model.
EditFile :: [].{

	## The arguments as sent; `replace_all` may be left out.
	Args := {
		path : Str,
		old_text : Str,
		new_text : Str,
		replace_all : Bool ?? False,
	}.{
		is_eq : _
		parser_for : _
	}

	## The arguments, checked.
	Checked : {
		path : Str,
		old_text : Str,
		new_text : Str,
		replace_all : Bool,
	}

	## A checked edit, ready to ask about and run: `text` is the whole file
	## after it (in the file's line endings), `line` that of the first match,
	## `count` how many places change.
	Edit : {
		path : Str,
		old_text : Str,
		new_text : Str,
		line : U64,
		count : U64,
		text : Str,
	}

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
				description: Tool.sentences([
					"Replace text in a file.",
					"Copy old_text exactly from read_file, including indentation.",
					"old_text must occur once.",
					"Add surrounding lines to make it unique, or set replace_all.",
				]),
				parameters: {
					type: "object",
					properties: {
						path: Tool.file_path,
						old_text: Tool.string("The exact text to replace."),
						new_text: Tool.string("The text to put in its place."),
						replace_all: Tool.boolean("Replace every occurrence, not just one."),
					},
					required: ["path", "old_text", "new_text"],
				},
			},
		}),
	}

	## The checked arguments, or the message for the model.
	parse : Str -> Try(Checked, Str)
	parse = |arguments| {
		args : Args
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid(arguments))
			}
		{ path: raw_path, old_text, new_text, replace_all } = args
		path = Tool.check_writable(raw_path)?
		if old_text.is_empty() {
			return Err("old_text is empty. Use write_file to create a file.")
		}
		if old_text == new_text {
			return Err("old_text and new_text are the same; nothing to change.")
		}
		Ok({ path, old_text, new_text, replace_all })
	}

	## The edit applied to the file as read. Line endings don't count when
	## matching; the result keeps the file's. `Err` holds the message for the model.
	prepare : Checked, ReadFile.Outcome -> Try(Edit, Str)
	prepare = |edit, outcome| {
		path = edit.path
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
			return Err(
				Tool.sentences([
					"old_text was not found in ${path}.",
					"Copy it exactly from read_file, including indentation.",
				]),
			)
		}
		if count > 1 and !edit.replace_all {
			n = count.to_str()
			return Err(
				Tool.sentences([
					"old_text was found ${n} times in ${path}.",
					"Add surrounding lines to pick one, or set replace_all to replace all ${n}.",
				]),
			)
		}
		edited = Str.join_with(pieces, lf(edit.new_text))
		text = if (current.contains("\r\n")) Str.replace_each(edited, "\n", "\r\n") else edited
		before = pieces.first() ?? ""
		line = Str.split_on(before, "\n").len()
		Ok({
			path,
			old_text: edit.old_text,
			new_text: edit.new_text,
			line,
			count,
			text,
		})
	}

	## The text the model gets back.
	result : Edit, WriteFile.Outcome -> Str
	result = |edit, outcome|
		match outcome {
			Ok({}) if edit.count == 1 => "Edited ${edit.path}."
			Ok({}) => "Edited ${edit.path}: replaced ${edit.count.to_str()} places."
			Err(Other(message)) => "Could not write ${edit.path}: ${message}."
		}

	## A few words for the user about how it went, like `edited · 5 places`.
	note : Edit, WriteFile.Outcome -> Str
	note = |edit, outcome|
		match outcome {
			Ok({}) if edit.count == 1 => "edited"
			Ok({}) => "edited · ${edit.count.to_str()} places"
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
		fields = "\"path\": \"<file>\", \"old_text\": \"<text>\", \"new_text\": \"<text>\""
		"Invalid arguments for edit_file. Send {${fields}}."
	} else {
		"The arguments were cut off. Edit large parts in smaller pieces."
	}

# Tests

# An edit of `old_text` to `new_text`, once.
once = |old_text, new_text| { path: "a.roc", old_text, new_text, replace_all: False }

# The edit of a.roc that `prepare` makes, at `line`, `count` places.
edit = |old_text, new_text, line, count, text| { path: "a.roc", old_text, new_text, line, count, text }

expect EditFile.tool.definition.starts_with("{\"function\":{\"description\":\"Replace text in a file.")

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_text\":\"y\"}") == Ok({ path: "a.roc", old_text: "x", new_text: "y", replace_all: False })

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_text\":\"y\",\"replace_all\":true}") == Ok({ path: "a.roc", old_text: "x", new_text: "y", replace_all: True })

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"\",\"new_text\":\"y\"}") == Err("old_text is empty. Use write_file to create a file.")

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_text\":\"x\"}") == Err("old_text and new_text are the same; nothing to change.")

expect EditFile.parse("{\"path\":\".git/config\",\"old_text\":\"x\",\"new_text\":\"y\"}").is_err()

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\"}") == Err("Invalid arguments for edit_file. Send {\"path\": \"<file>\", \"old_text\": \"<text>\", \"new_text\": \"<text>\"}.")

expect EditFile.parse("{\"path\":\"a.roc\",\"old_text\":\"x\",\"new_te") == Err("The arguments were cut off. Edit large parts in smaller pieces.")

expect EditFile.prepare(once("b", "B"), Ok("a\nb\nc\n")) == Ok(edit("b", "B", 2, 1, "a\nB\nc\n"))

# Deleting: new_text may be empty.
expect EditFile.prepare(once("b\n", ""), Ok("a\nb\nc\n")) == Ok(edit("b\n", "", 2, 1, "a\nc\n"))

expect EditFile.prepare(once("x", "y"), Ok("a\nb\n")) == Err("old_text was not found in a.roc. Copy it exactly from read_file, including indentation.")

expect EditFile.prepare(once("x", "y"), Ok("x\nx\n")) == Err("old_text was found 2 times in a.roc. Add surrounding lines to pick one, or set replace_all to replace all 2.")

expect EditFile.prepare({ path: "a.roc", old_text: "x", new_text: "y", replace_all: True }, Ok("x\nx\n")) == Ok(edit("x", "y", 1, 2, "y\ny\n"))

# A CRLF file matches text sent with \n, and stays CRLF.
expect EditFile.prepare(once("a\nb", "A\nB\nX"), Ok("a\r\nb\r\nc\r\n")) == Ok(edit("a\nb", "A\nB\nX", 1, 1, "A\r\nB\r\nX\r\nc\r\n"))

expect EditFile.prepare(once("x", "y"), Err(NotFound)) == Err("File not found: a.roc. Use write_file to create it.")

expect EditFile.result(edit("x", "y", 1, 1, ""), Ok({})) == "Edited a.roc."

expect EditFile.result(edit("x", "y", 1, 5, ""), Ok({})) == "Edited a.roc: replaced 5 places."

expect EditFile.result(edit("x", "y", 1, 1, ""), Err(Other("denied"))) == "Could not write a.roc: denied."

expect EditFile.note(edit("x", "y", 1, 1, ""), Ok({})) == "edited"

expect EditFile.note(edit("x", "y", 1, 5, ""), Ok({})) == "edited · 5 places"
