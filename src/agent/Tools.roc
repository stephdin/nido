import ./Tool
import ./tools/EditFile
import ./tools/ListDir
import ./tools/ReadFile
import ./tools/RunCommand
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

	## The port for commands. `name` says which shell, for the system prompt
	## (e.g. `bash on Windows`). `run!` runs a command line in the project
	## folder, reporting milliseconds and output so far about every second, and
	## stops it after the timeout or on Ctrl+C.
	Shell : {
		name : Str,
		run! : Str, U64, ({ ms : U64, output : Str } => {}) => RunCommand.Outcome,
	}

	## Progress while a command runs, and how it ended.
	CommandEvent : [Progress({ ms : U64, output : Str }), Ended(RunCommand.Outcome)]

	## A checked tool call, ready to run.
	Action : [
		ReadFile(Str),
		ListDir(Str),
		WriteFile({ path : Str, content : Str, lines : U64, existing : WriteFile.Existing }),

		## `text`: the whole file after the edit; `line` of the first match, `count` places.
		EditFile({ path : Str, old_text : Str, new_text : Str, line : U64, count : U64, text : Str }),
		RunCommand(Str),
	]

	## Every tool, in the order nido shows them.
	all : List(Tool.Spec)
	all = [ReadFile.tool, ListDir.tool, WriteFile.tool, EditFile.tool, RunCommand.tool]

	## The tool the model calls by `name`.
	find : Str -> Try(Tool.Spec, [NotFound])
	find = |tool_name| all.keep_if(|tool| tool.name == tool_name).first().map_err(|_| NotFound)

	## What the model may do with each tool: run it unasked, ask first, or not at all.
	Permissions : List({ tool : Str, permission : Tool.Permission })

	## Every tool with its default permission.
	defaults : Permissions
	defaults = all.map(|tool| { tool: tool.name, permission: tool.default })

	## The permission for a tool by the name the model calls it. A tool missing
	## from `p` has its default; an unknown tool asks.
	permission : Permissions, Str -> Tool.Permission
	permission = |p, tool_name|
		match p.keep_if(|entry| entry.tool == tool_name).first() {
			Ok(entry) => entry.permission
			Err(_) => find(tool_name).map_ok(|tool| tool.default) ?? Ask
		}

	## The definitions of the tools not denied, as a JSON array for the request.
	definitions : Permissions -> Str
	definitions = |p| {
		offered = all.keep_if(|tool| permission(p, tool.name) != Deny).map(|tool| tool.definition)
		"[${Str.join_with(offered, ",")}]"
	}

	## Check a call before it runs (or is shown for approval); a write or edit
	## reads the file first. `Err` holds the message for the model.
	prepare! : Files, Chat.ToolCall => Try(Action, Str)
	prepare! = |files, call|
		match call.name {
			"read_file" => ReadFile.parse(call.arguments).map_ok(|path| ReadFile(path))
			"list_dir" => ListDir.parse(call.arguments).map_ok(|path| ListDir(path))
			"write_file" =>
				match WriteFile.parse(call.arguments) {
					Ok({ path, content }) =>
						WriteFile.existing(path, (files.read_file!)(path))
							.map_ok(|existing| WriteFile({ path, content, lines: WriteFile.line_count(content), existing }))
					Err(message) => Err(message)
				}
			"edit_file" =>
				match EditFile.parse(call.arguments) {
					Ok(e) =>
						EditFile.apply(e.path, (files.read_file!)(e.path), { old_text: e.old_text, new_text: e.new_text, replace_all: e.replace_all })
							.map_ok(|applied| EditFile({ path: e.path, old_text: e.old_text, new_text: e.new_text, line: applied.line, count: applied.count, text: applied.text }))
					Err(message) => Err(message)
				}
			"run_command" => RunCommand.parse(call.arguments).map_ok(|command| RunCommand(command))
			unknown => Err("Unknown tool: ${unknown}. Available tools: ${Str.join_with(all.map(|tool| tool.name), ", ")}.")
		}

	## Run a checked call. Returns the text the model gets back and a note for
	## the user (empty for commands, which show their output). `Stopped`:
	## Ctrl+C stopped a command, so the turn ends.
	perform! : Files, Shell, Action, (CommandEvent => {}) => Try({ text : Str, note : Str }, [Stopped(Str)])
	perform! = |files, shell, action, on_command!|
		match action {
			ReadFile(path) => {
				outcome = (files.read_file!)(path)
				Ok({ text: ReadFile.result(path, outcome), note: ReadFile.note(outcome) })
			}
			ListDir(path) => {
				outcome = (files.list_dir!)(path)
				Ok({ text: ListDir.result(path, outcome), note: ListDir.note(outcome) })
			}
			WriteFile(w) => {
				outcome = (files.write_file!)(w.path, WriteFile.text(w.content, w.existing))
				Ok({ text: WriteFile.result(w.path, w.lines, w.existing, outcome), note: WriteFile.note(w.lines, w.existing, outcome) })
			}
			EditFile(e) => {
				outcome = (files.write_file!)(e.path, e.text)
				Ok({ text: EditFile.result(e.path, e.count, outcome), note: EditFile.note(e.count, outcome) })
			}
			RunCommand(command) => {
				outcome = (shell.run!)(command, RunCommand.timeout_ms, |progress| on_command!(Progress(progress)))
				on_command!(Ended(outcome))
				text = RunCommand.result(outcome)
				match outcome {
					Err(Stopped(_)) => Err(Stopped(text))
					_ => Ok({ text, note: "" })
				}
			}
		}

	## The tool an action came from.
	spec : Action -> Tool.Spec
	spec = |action|
		match action {
			ReadFile(_) => ReadFile.tool
			ListDir(_) => ListDir.tool
			WriteFile(_) => WriteFile.tool
			EditFile(_) => EditFile.tool
			RunCommand(_) => RunCommand.tool
		}

	## The tool an action came from, as the model calls it.
	name : Action -> Str
	name = |action| spec(action).name

	## What the user sees for a call that didn't pass `prepare!`: the tool and
	## its path, or the start of the raw arguments.
	summary : Chat.ToolCall -> { tool : Str, detail : Str }
	summary = |call| {
		detail =
			match (call.name, Tool.path_in(call.arguments)) {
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

# Every tool set to `permission`.
all_set = |permission| Tools.all.map(|tool| { tool: tool.name, permission })

all_allowed = all_set(Allow)

expect Tools.definitions(all_allowed).starts_with("[{\"function\":{\"description\":\"Read a text file")

expect Tools.definitions(all_allowed).contains("\"run_command\"")

expect !Tools.definitions([{ tool: "run_command", permission: Deny }]).contains("\"run_command\"")

expect Tools.definitions(all_set(Deny)) == "[]"

expect Tools.permission([{ tool: "edit_file", permission: Allow }], "edit_file") == Allow

# Missing from the list: the tool's default.
expect Tools.permission([], "read_file") == Allow

expect Tools.permission([], "write_file") == Ask

expect Tools.permission(all_allowed, "search") == Ask

expect Tools.find("list_dir").map_ok(|tool| tool.verb) == Ok("list")

expect Tools.find("search").is_err()

expect Tools.name(ListDir(".")) == "list_dir"

expect Tools.summary(call("read_file", "{\"path\":\"src/main.roc\"}")) == { tool: "read_file", detail: "src/main.roc" }

expect Tools.summary(call("read_file", "{\"path\":\"../x\"}")) == { tool: "read_file", detail: "../x" }

expect Tools.summary(call("read_file", "not json")) == { tool: "read_file", detail: "not json" }

expect Tools.summary(call("list_dir", "{}")) == { tool: "list_dir", detail: "." }

expect Tools.summary(call("list_dir", "{\"path\":\"src\"}")) == { tool: "list_dir", detail: "src" }

# Cut-off arguments of a write: the first line, at most 60 bytes.
expect Tools.summary(call("write_file", "{\"content\":\"a\nb")) == { tool: "write_file", detail: "{\"content\":\"a…" }
