import ./Tool
import ./tools/DeletePath
import ./tools/EditFile
import ./tools/FindPath
import ./tools/Grep
import ./tools/ListDir
import ./tools/MovePath
import ./tools/ReadFile
import ./tools/RunCommand
import ./tools/WriteFile
import ../llm/Chat

## The tools nido offers the model. Each lives in `tools/`; only `prepare!`
## and `perform!` have effects.
Tools :: [].{

	## Every file under a path, or why the walk failed.
	Walk : Try(List(Str), [NotFound, Other(Str)])

	## The port for file access. Paths are relative to the project root;
	## `write_file!` creates missing folders.
	Files : {
		read_file! : Str => ReadFile.Outcome,
		list_dir! : Str => ListDir.Outcome,
		write_file! : Str, Str => WriteFile.Outcome,
		walk! : Str => Walk,
		delete! : Str => DeletePath.Outcome,
		move! : Str, Str => MovePath.Outcome,
	}

	## Progress while a command runs: the time and the bounded output so far.
	CommandProgress : { ms : U64, output : RunCommand.Output }

	## The port for commands. `name` says which shell, for the system prompt; `run!` runs
	## a line in the project folder, reports each second, stops on timeout or Ctrl+C.
	Shell : {
		name : Str,
		run! : Str, U64, (CommandProgress => {}) => RunCommand.Outcome,
	}

	## Progress while a command runs, and how it ended.
	CommandEvent : [Progress(CommandProgress), Ended(RunCommand.Outcome)]

	## A checked tool call, ready to run.
	Action : [
		ReadFile(ReadFile.Read),
		ListDir(ListDir.Checked),
		Grep(Grep.Query),
		FindPath(FindPath.Query),
		WriteFile(WriteFile.Write),
		EditFile(EditFile.Edit),
		DeletePath(DeletePath.Deletion),
		MovePath(MovePath.Checked),
		RunCommand(Str),
	]

	## What the user answers to an action that needs approval. `Stop`: Ctrl+C.
	Approval : [Allow, AllowAlways, Deny(Str), Stop]

	## A performed action: the result for the model, the note for the user, and
	## the path if it was a successful `read_file`.
	Done : {
		result : Str,
		note : Str,
		read : Try(Str, [NotRead]),
	}

	## Every tool, in the order nido shows them.
	all : List(Tool.Spec)
	all = [
		ReadFile.tool,
		ListDir.tool,
		Grep.tool,
		FindPath.tool,
		WriteFile.tool,
		EditFile.tool,
		DeletePath.tool,
		MovePath.tool,
		RunCommand.tool,
	]

	## The tool the model calls by this name.
	find : Str -> Try(Tool.Spec, [NotFound])
	find = |tool_name| all.keep_if(|tool| tool.name == tool_name).first().map_err(|_| NotFound)

	## What the model may do with each tool: run it unasked, ask first, or not at all.
	Permissions : List({ tool : Str, permission : Tool.Permission })

	## Every tool with its default permission.
	defaults : Permissions
	defaults = all.map(|tool| { tool: tool.name, permission: tool.default })

	## The permission for a tool by the name the model calls it. A tool missing
	## from `permissions` has its default; an unknown tool asks.
	permission : Permissions, Str -> Tool.Permission
	permission = |permissions, tool_name|
		match permissions.keep_if(|entry| entry.tool == tool_name).first() {
			Ok(entry) => entry.permission
			Err(_) => find(tool_name).map_ok(|tool| tool.default) ?? Ask
		}

	## The tools the model is offered: every tool not denied, in `all` order.
	offered : Permissions -> List(Tool.Spec)
	offered = |permissions| all.keep_if(|tool| permission(permissions, tool.name) != Deny)

	## The definitions of the tools not denied, as a JSON array for the request.
	definitions : Permissions -> Str
	definitions = |permissions| {
		defs = offered(permissions).map(|tool| tool.definition)
		"[${Str.join_with(defs, ",")}]"
	}

	## Check a call before it runs (or is shown for approval); a write or edit
	## reads the file first, and changing an existing file needs a read path.
	## `Err` holds the message for the model.
	prepare! : Files, Chat.ToolCall, List(Str) => Try(Action, Str)
	prepare! = |files, call, read|
		match call.name {
			"read_file" => ReadFile.parse(call.arguments).map_ok(|parsed| ReadFile(parsed))
			"list_dir" => ListDir.parse(call.arguments).map_ok(|listing| ListDir(listing))
			"grep" => Grep.parse(call.arguments).map_ok(|query| Grep(query))
			"find_path" => FindPath.parse(call.arguments).map_ok(|query| FindPath(query))
			"write_file" => {
				args = WriteFile.parse(call.arguments)?
				outcome = (files.read_file!)(args.path)
				prepared = WriteFile.prepare(args, outcome)?
				match prepared.existing {
					New => Ok(WriteFile(prepared))
					Replaces(_) =>
						read_before_change(read, args.path).map_ok(|_| WriteFile(prepared))
				}
			}
			"edit_file" => {
				args = EditFile.parse(call.arguments)?
				outcome = (files.read_file!)(args.path)
				edit = EditFile.prepare(args, outcome)?
				read_before_change(read, args.path).map_ok(|_| EditFile(edit))
			}
			"delete_path" => {
				checked = DeletePath.parse(call.arguments)?
				target =
					match (files.list_dir!)(checked.path) {
						Ok(entries) =>
							DeletePath.folder_target(
								entries.keep_if(|e| !e.is_dir).len(),
								entries.keep_if(|e| e.is_dir).len(),
							)
						Err(NotADirectory) =>
							match (files.read_file!)(checked.path) {
								Ok(text) => DeletePath.file_target(text)
								Err(NotFound) => DeletePath.missing_target
								Err(IsADirectory) => DeletePath.missing_target
								Err(Other(_)) => DeletePath.file_target("")
							}
						Err(NotFound) => DeletePath.missing_target
						Err(Other(message)) => DeletePath.unreadable_target(message)
					}
				DeletePath.prepare(checked, target).map_ok(|deletion| DeletePath(deletion))
			}
			"move_path" => {
				checked = MovePath.parse(call.arguments)?
				from_status = MovePath.presence((files.walk!)(checked.from))
				to_status = MovePath.presence((files.walk!)(checked.to))
				MovePath.prepare(checked, from_status, to_status).map_ok(|move| MovePath(move))
			}
			"run_command" => RunCommand.parse(call.arguments).map_ok(|command| RunCommand(command))
			unknown => {
				names = Str.join_with(all.map(|tool| tool.name), ", ")
				Err("Unknown tool: ${unknown}. Available tools: ${names}.")
			}
		}

	## Run a checked call: the text for the model and a note for the user (none for
	## commands, which show their output). `Stopped`: Ctrl+C ended a command.
	perform! : Files, Shell, Action, (CommandEvent => {}) => Try(Done, [Stopped(Str)])
	perform! = |files, shell, action, on_command!|
		match action {
			ReadFile(read) => {
				outcome = (files.read_file!)(read.path)
				read_path =
					match outcome {
						Ok(_) => Ok(read.path)
						Err(_) => Err(NotRead)
					}
				Ok({
					result: ReadFile.result(read, outcome),
					note: ReadFile.note(read, outcome),
					read: read_path,
				})
			}
			ListDir(listing) => {
				outcome = (files.list_dir!)(listing.path)
				Ok({
					result: ListDir.result(listing, outcome),
					note: ListDir.note(outcome),
					read: Err(NotRead),
				})
			}
			Grep(query) => {
				outcome =
					match (files.walk!)(query.path) {
						Err(NotFound) => Err(NotFound)
						Err(Other(message)) => Err(Other(message))
						Ok(paths) => {
							var $state = Grep.start(query)
							for path in Grep.select(query, paths) {
								$state = Grep.add($state, path, (files.read_file!)(path))
							}
							Ok($state)
						}
					}
				Ok({
					result: Grep.result(query, outcome),
					note: Grep.note(query, outcome),
					read: Err(NotRead),
				})
			}
			FindPath(query) => {
				outcome = (files.walk!)(".")
				Ok({
					result: FindPath.result(query, outcome),
					note: FindPath.note(query, outcome),
					read: Err(NotRead),
				})
			}
			WriteFile(write) => {
				outcome = (files.write_file!)(write.path, WriteFile.text(write))
				Ok({
					result: WriteFile.result(write, outcome),
					note: WriteFile.note(write, outcome),
					read: Err(NotRead),
				})
			}
			EditFile(edit) => {
				outcome = (files.write_file!)(edit.path, edit.text)
				Ok({
					result: EditFile.result(edit, outcome),
					note: EditFile.note(edit, outcome),
					read: Err(NotRead),
				})
			}
			DeletePath(deletion) => {
				outcome = (files.delete!)(deletion.path)
				result = DeletePath.result(deletion, outcome)
				note = DeletePath.note(deletion, outcome)
				Ok({ result, note, read: Err(NotRead) })
			}
			MovePath(move) => {
				outcome = (files.move!)(move.from, move.to)
				result = MovePath.result(move, outcome)
				note = MovePath.note(move, outcome)
				Ok({ result, note, read: Err(NotRead) })
			}
			RunCommand(command) => {
				on_progress! = |progress| on_command!(Progress(progress))
				outcome = (shell.run!)(command, RunCommand.timeout_ms, on_progress!)
				on_command!(Ended(outcome))
				result = RunCommand.result(outcome)
				match outcome {
					Err(Stopped(_)) => Err(Stopped(result))
					_ => Ok({ result, note: "", read: Err(NotRead) })
				}
			}
		}

	## The tool an action came from.
	spec : Action -> Tool.Spec
	spec = |action|
		match action {
			ReadFile(_) => ReadFile.tool
			ListDir(_) => ListDir.tool
			Grep(_) => Grep.tool
			FindPath(_) => FindPath.tool
			WriteFile(_) => WriteFile.tool
			EditFile(_) => EditFile.tool
			DeletePath(_) => DeletePath.tool
			MovePath(_) => MovePath.tool
			RunCommand(_) => RunCommand.tool
		}

	## The name of an action's tool, as the model calls it: `read_file`.
	name : Action -> Str
	name = |action| spec(action).name

	## What the user sees for a call that didn't pass `prepare!`: the tool and
	## its path, or the start of the raw arguments.
	summary : Chat.ToolCall -> { tool : Str, detail : Str }
	summary = |call| {
		detail =
			match call.name {
				"grep" | "find_path" =>
					match Tool.pattern_in(call.arguments) {
						Ok(pattern) if !pattern.trim().is_empty() => pattern
						_ => shortened(call.arguments)
					}
				"move_path" =>
					match Tool.move_in(call.arguments) {
						Ok(paths) if !paths.from.trim().is_empty() or !paths.to.trim().is_empty() =>
							"${paths.from} → ${paths.to}"
						_ => shortened(call.arguments)
					}
				"list_dir" =>
					match Tool.path_in(call.arguments) {
						Ok(path) if path.trim().is_empty() => "."
						Ok(path) => path
						Err(_) => shortened(call.arguments)
					}
				_ =>
					match Tool.path_in(call.arguments) {
						Ok(path) => path
						Err(_) => shortened(call.arguments)
					}
			}
		{ tool: call.name, detail }
	}
}

## The path with `/`, no empty or `.` segments, for comparing read paths.
path_key : Str -> Str
path_key = |path| {
	segments =
		Str.split_on(Str.replace_each(path, "\\", "/"), "/")
			.keep_if(|segment| segment != "" and segment != ".")
	Str.join_with(segments, "/")
}

## Refuse a change to a file the model hasn't read in this conversation.
read_before_change : List(Str), Str -> Try({}, Str)
read_before_change = |read, path| {
	key = path_key(path)
	seen = !read.keep_if(|seen_path| path_key(seen_path) == key).is_empty()
	if seen {
		Ok({})
	} else {
		Err("Read ${path} before changing it.")
	}
}

## Raw arguments can hold a whole file.
shortened : Str -> Str
shortened = |text| {
	line = Str.split_on(text, "\n").first() ?? ""
	short = Tool.shorten(line, 60)
	if line == text {
		short
	} else if short == line {
		"${short}…"
	} else {
		short
	}
}

# Tests

call = |name, arguments| { id: "c1", name, arguments }

expect path_key("./src/a.roc") == "src/a.roc"

expect path_key("src\\a.roc") == "src/a.roc"

expect read_before_change(["src/a.roc"], "src/a.roc") == Ok({})

expect read_before_change([], "src/a.roc") == Err("Read src/a.roc before changing it.")

expect read_before_change(["src/a.roc"], "./src/a.roc") == Ok({})

# Every tool set to `permission`.
all_set = |permission| Tools.all.map(|tool| { tool: tool.name, permission })

all_allowed = all_set(Allow)

expect Tools.definitions(all_allowed).starts_with("[{\"function\":{\"description\":\"Read a text file")

expect Tools.definitions(all_allowed).contains("\"run_command\"")

expect !Tools.definitions([{ tool: "run_command", permission: Deny }]).contains("\"run_command\"")

expect Tools.definitions(all_set(Deny)) == "[]"

expect Tools.offered(all_allowed).map(|tool| tool.name) == Tools.all.map(|tool| tool.name)

expect Tools.offered([{ tool: "run_command", permission: Deny }]).map(|tool| tool.name) == ["read_file", "list_dir", "grep", "find_path", "write_file", "edit_file", "delete_path", "move_path"]

expect Tools.offered(all_set(Deny)) == []

expect Tools.permission([{ tool: "edit_file", permission: Allow }], "edit_file") == Allow

# Missing from the list: the tool's default.
expect Tools.permission([], "read_file") == Allow

expect Tools.permission([], "write_file") == Ask

expect Tools.permission([], "grep") == Allow

expect Tools.permission([], "find_path") == Allow

expect Tools.permission([], "delete_path") == Ask

expect Tools.permission([], "move_path") == Ask

expect Tools.permission(all_allowed, "search") == Ask

expect Tools.find("list_dir").map_ok(|tool| tool.verb) == Ok("list")

expect Tools.find("search").is_err()

expect Tools.name(ListDir({ path: ".", offset: 0 })) == "list_dir"

expect Tools.name(FindPath({ pattern: "*.roc", offset: 0 })) == "find_path"

expect Tools.summary(call("read_file", "{\"path\":\"src/main.roc\"}")) == { tool: "read_file", detail: "src/main.roc" }

expect Tools.summary(call("read_file", "{\"path\":\"../x\"}")) == { tool: "read_file", detail: "../x" }

expect Tools.summary(call("read_file", "not json")) == { tool: "read_file", detail: "not json" }

expect Tools.summary(call("list_dir", "{}")) == { tool: "list_dir", detail: "." }

expect Tools.summary(call("list_dir", "{\"path\":\"src\"}")) == { tool: "list_dir", detail: "src" }

expect Tools.summary(call("grep", "{\"pattern\":\"foo\",\"path\":\"src\"}")) == { tool: "grep", detail: "foo" }

expect Tools.summary(call("find_path", "{\"pattern\":\"**/*.roc\"}")) == { tool: "find_path", detail: "**/*.roc" }

expect Tools.summary(call("delete_path", "{\"path\":\"src/old\"}")) == { tool: "delete_path", detail: "src/old" }

expect Tools.summary(call("move_path", "{\"from\":\"src/a.roc\",\"to\":\"src/b.roc\"}")) == { tool: "move_path", detail: "src/a.roc → src/b.roc" }

# Cut-off arguments of a write: the first line, at most 60 bytes.
expect Tools.summary(call("write_file", "{\"content\":\"a\nb")) == { tool: "write_file", detail: "{\"content\":\"a…" }

# A cut inside a multi-byte character keeps the text before it.
expect {
	text = "a${Str.repeat("é", 40)}"
	Tools.summary(call("write_file", text)) == { tool: "write_file", detail: "a${Str.repeat("é", 29)}…" }
}
