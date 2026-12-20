import ./tools/EditFile
import ./tools/ListDir
import ./tools/PathArg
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
	CommandEvent : [Running({ ms : U64, output : Str }), Finished(RunCommand.Outcome)]

	## A checked tool call, ready to run.
	Action : [
		Read(Str),
		Listing(Str),
		Write({ path : Str, content : Str, lines : U64, existing : WriteFile.Existing }),

		## `text`: the whole file after the edit; `line` of the first match, `count` places.
		Edit({ path : Str, old_text : Str, new_text : Str, line : U64, count : U64, text : Str }),
		Run(Str),
	]

	## What the model may do with each tool: run it unasked, ask first, or not at all.
	Permissions : {
		read_file : Permission,
		list_dir : Permission,
		write_file : Permission,
		edit_file : Permission,
		run_command : Permission,
	}

	Permission : [Allow, Ask, Deny]

	## The permission for a tool by the name the model calls it; unknown tools ask.
	permission : Permissions, Str -> Permission
	permission = |p, tool|
		match tool {
			"read_file" => p.read_file
			"list_dir" => p.list_dir
			"write_file" => p.write_file
			"edit_file" => p.edit_file
			"run_command" => p.run_command
			_ => Ask
		}

	## The definitions of the tools not denied, as a JSON array for the request.
	definitions : Permissions -> Str
	definitions = |p| {
		all = [
			("read_file", ReadFile.definition),
			("list_dir", ListDir.definition),
			("write_file", WriteFile.definition),
			("edit_file", EditFile.definition),
			("run_command", RunCommand.definition),
		]
		offered = all.keep_if(|(tool, _)| permission(p, tool) != Deny).map(|(_, definition)| definition)
		"[${Str.join_with(offered, ",")}]"
	}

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
			"run_command" => RunCommand.parse(call.arguments).map_ok(|command| Run(command))
			unknown => Err("Unknown tool: ${unknown}. Available tools: read_file, list_dir, write_file, edit_file, run_command.")
		}

	## Run a checked call. Returns the text the model gets back and a note for
	## the user (empty for commands, which show their output). `Stopped`:
	## Ctrl+C stopped a command, so the turn ends.
	perform! : Files, Shell, Action, (CommandEvent => {}) => Try({ text : Str, note : Str }, [Stopped(Str)])
	perform! = |files, shell, action, on_command!|
		match action {
			Read(path) => {
				outcome = (files.read_file!)(path)
				Ok({ text: ReadFile.result(path, outcome), note: ReadFile.note(outcome) })
			}
			Listing(path) => {
				outcome = (files.list_dir!)(path)
				Ok({ text: ListDir.result(path, outcome), note: ListDir.note(outcome) })
			}
			Write(w) => {
				outcome = (files.write_file!)(w.path, WriteFile.text(w.content, w.existing))
				Ok({ text: WriteFile.result(w.path, w.lines, w.existing, outcome), note: WriteFile.note(w.lines, w.existing, outcome) })
			}
			Edit(e) => {
				outcome = (files.write_file!)(e.path, e.text)
				Ok({ text: EditFile.result(e.path, e.count, outcome), note: EditFile.note(e.count, outcome) })
			}
			Run(command) => {
				outcome = (shell.run!)(command, RunCommand.timeout_ms, |progress| on_command!(Running(progress)))
				on_command!(Finished(outcome))
				text = RunCommand.result(outcome)
				match outcome {
					Err(Stopped(_)) => Err(Stopped(text))
					_ => Ok({ text, note: "" })
				}
			}
		}

	## The tool an action came from, as the model calls it.
	name : Action -> Str
	name = |action|
		match action {
			Read(_) => "read_file"
			Listing(_) => "list_dir"
			Write(_) => "write_file"
			Edit(_) => "edit_file"
			Run(_) => "run_command"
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

all_allowed = { read_file: Allow, list_dir: Allow, write_file: Allow, edit_file: Allow, run_command: Allow }

expect Tools.definitions(all_allowed).starts_with("[{\"function\":{\"description\":\"Read a text file")

expect Tools.definitions(all_allowed).contains("\"run_command\"")

expect !Tools.definitions({ ..all_allowed, run_command: Deny }).contains("\"run_command\"")

expect Tools.definitions({ read_file: Deny, list_dir: Deny, write_file: Deny, edit_file: Deny, run_command: Deny }) == "[]"

expect Tools.permission({ ..all_allowed, edit_file: Ask }, "edit_file") == Ask

expect Tools.permission(all_allowed, "search") == Ask

expect Tools.name(Listing(".")) == "list_dir"

expect Tools.summary(call("read_file", "{\"path\":\"src/main.roc\"}")) == { tool: "read_file", detail: "src/main.roc" }

expect Tools.summary(call("read_file", "{\"path\":\"../x\"}")) == { tool: "read_file", detail: "../x" }

expect Tools.summary(call("read_file", "not json")) == { tool: "read_file", detail: "not json" }

expect Tools.summary(call("list_dir", "{}")) == { tool: "list_dir", detail: "." }

expect Tools.summary(call("list_dir", "{\"path\":\"src\"}")) == { tool: "list_dir", detail: "src" }

# Cut-off arguments of a write: the first line, at most 60 bytes.
expect Tools.summary(call("write_file", "{\"content\":\"a\nb")) == { tool: "write_file", detail: "{\"content\":\"a…" }
