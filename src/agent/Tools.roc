import ./tools/EditFile
import ./tools/ListDir
import ./tools/PathArg
import ./tools/ReadFile
import ./tools/WriteFile
import ../llm/Chat

## The tools nido offers the model. Each lives in `tools/`; only `prepare!`
## and `perform!` have effects.
Tools :: [].{

	## The port for file access. Paths are relative to the project root;
	## `write_file!` creates missing folders.
	Files : {
		read_file! : Str => ReadFile.Outcome,
		list_dir! : Str => ListDir.Outcome,
		write_file! : Str, Str => WriteFile.Outcome,
	}

	## A checked tool call, ready to run.
	Action : [
		Read(Str),
		Listing(Str),
		Write({ path : Str, content : Str, lines : U64, existing : WriteFile.Existing }),

		## `text`: the whole file after the edit; `line` of the first match, `count` places.
		Edit({ path : Str, old_text : Str, new_text : Str, line : U64, count : U64, text : Str }),
	]

	## The tool definitions for the request, as a JSON array.
	definitions : Str
	definitions = "[${Str.join_with([ReadFile.definition, ListDir.definition, WriteFile.definition, EditFile.definition], ",")}]"

	## Check a call before it runs (or is shown for approval); a write or edit
	## reads the file first. `Err` holds the message for the model.
	prepare! : Files, Chat.ToolCall => Try(Action, Str)
	prepare! = |files, call|
		match call.name {
			"read_file" => ReadFile.parse(call.arguments).map_ok(|path| Read(path))
			"list_dir" => ListDir.parse(call.arguments).map_ok(|path| Listing(path))
			"write_file" =>
				match WriteFile.parse(call.arguments) {
					Ok({ path, content }) =>
						WriteFile.existing(path, (files.read_file!)(path))
							.map_ok(|existing| Write({ path, content, lines: WriteFile.line_count(content), existing }))
					Err(message) => Err(message)
				}
			"edit_file" =>
				match EditFile.parse(call.arguments) {
					Ok(e) =>
						EditFile.apply(e.path, (files.read_file!)(e.path), { old_text: e.old_text, new_text: e.new_text, replace_all: e.replace_all })
							.map_ok(|applied| Edit({ path: e.path, old_text: e.old_text, new_text: e.new_text, line: applied.line, count: applied.count, text: applied.text }))
					Err(message) => Err(message)
				}
			unknown => Err("Unknown tool: ${unknown}. Available tools: read_file, list_dir, write_file, edit_file.")
		}

	## Run a checked call and return the text the model gets back.
	perform! : Files, Action => Str
	perform! = |files, action|
		match action {
			Read(path) => ReadFile.result(path, (files.read_file!)(path))
			Listing(path) => ListDir.result(path, (files.list_dir!)(path))
			Write(w) => WriteFile.result(w.path, w.lines, w.existing, (files.write_file!)(w.path, WriteFile.text(w.content, w.existing)))
			Edit(e) => EditFile.result(e.path, e.count, (files.write_file!)(e.path, e.text))
		}

	## Whether the action changes the project, so the user approves it first.
	changes : Action -> Bool
	changes = |action|
		match action {
			Read(_) | Listing(_) => False
			Write(_) | Edit(_) => True
		}

	## The tool an action came from, as the model calls it.
	name : Action -> Str
	name = |action|
		match action {
			Read(_) => "read_file"
			Listing(_) => "list_dir"
			Write(_) => "write_file"
			Edit(_) => "edit_file"
		}

	## What the user sees for a call that didn't pass `prepare!`: the tool and
	## its path, or the start of the raw arguments.
	summary : Chat.ToolCall -> { tool : Str, detail : Str }
	summary = |call| {
		detail =
			match (call.name, PathArg.decode(call.arguments)) {
				("list_dir", Ok(path)) if path.trim().is_empty() => "."
				(_, Ok(path)) => path
				_ => shortened(call.arguments)
			}
		{ tool: call.name, detail }
	}
}

## Raw arguments can hold a whole file.
shortened : Str -> Str
shortened = |text| {
	line = Str.split_on(text, "\n").first() ?? ""
	short = Str.from_utf8(line.to_utf8().take_first(60)) ?? ""
	if (short == text) text else "${short}…"
}

# Tests

call = |name, arguments| { id: "c1", name, arguments }

expect Tools.definitions.starts_with("[{\"function\":{\"description\":\"Read a text file")

expect Tools.changes(Read("a.roc")) == False

expect Tools.name(Listing(".")) == "list_dir"

expect Tools.changes(Write({ path: "a.roc", content: "", lines: 0, existing: New })) == True

expect Tools.summary(call("read_file", "{\"path\":\"src/main.roc\"}")) == { tool: "read_file", detail: "src/main.roc" }

expect Tools.summary(call("read_file", "{\"path\":\"../x\"}")) == { tool: "read_file", detail: "../x" }

expect Tools.summary(call("read_file", "not json")) == { tool: "read_file", detail: "not json" }

expect Tools.summary(call("list_dir", "{}")) == { tool: "list_dir", detail: "." }

expect Tools.summary(call("list_dir", "{\"path\":\"src\"}")) == { tool: "list_dir", detail: "src" }

# Cut-off arguments of a write: the first line, at most 60 bytes.
expect Tools.summary(call("write_file", "{\"content\":\"a\nb")) == { tool: "write_file", detail: "{\"content\":\"a…" }
