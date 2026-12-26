import ./Ansi
import ./View
import ../agent/Tool
import ../agent/Tools
import ../agent/tools/RunCommand
import ../llm/Chat

## What nido prints for tool calls: a line per call, the preview and the
## question before a change, and a command's progress and last lines. Pure.
ToolView :: [].{

	## A call that runs without asking: `▸ reading src/main.roc`. Its note
	## follows on the same line, except for commands, which show their output.
	started : Tools.Action -> Str
	started = |action|
		match action {
			RunCommand(_) => "${doing(action)}\n"
			_ => "${doing(action)}  "
		}

	## How a call went, after `started` or the approval question; none for commands.
	finished : Tools.Action, Str -> Str
	finished = |action, note|
		match action {
			RunCommand(_) => ""
			_ => "${Ansi.dim(note)}\n"
		}

	## A call that can't run, as the model sent it, and the message it gets.
	refused : Chat.ToolCall, Str -> Str
	refused = |call, message| {
		s = Tools.summary(call)
		"${tool_line(verb(s.tool), s.detail)}\n${View.rail}${Ansi.dim(message)}\n"
	}

	## A call not run because the user denied an earlier one: `▸ skipped write a.roc`, dim.
	skipped : Chat.ToolCall -> Str
	skipped = |call| {
		s = Tools.summary(call)
		"${Ansi.dim("▸ skipped ${verb(s.tool)} ${s.detail}")}\n"
	}

	## The status line while a command runs: `◌ running · 47s · Compiling src/main.roc…`.
	progress : Tools.CommandProgress -> Str
	progress = |{ ms, output }| {
		seconds = "${(ms // 1000).to_str()}s"
		detail =
			match last_lines(recent_output(output), 1) {
				[line] => " · ${seconds} · ${Tool.shorten(line, 60)}"
				_ => " · ${seconds}"
			}
		View.busy_line("running", Ansi.dim(detail))
	}

	## After a command: its last lines dimmed, and how it ended unless with exit code 0.
	ended : RunCommand.Outcome -> Str
	ended = |outcome| {
		minutes = (RunCommand.timeout_ms // 60000).to_str()
		(output, ending) =
			match outcome {
				Ok({ status, output: o }) => (recent_output(o), status_words(status))
				Err(TimedOut(o)) => (recent_output(o), ["stopped after ${minutes} minutes"])
				Err(Stopped(o)) => (recent_output(o), [])
				Err(Failed(message)) => ("", ["could not run: ${message}"])
			}
		kept = last_lines(output, finished_lines).concat(ending)
		lines = kept.map(|line| "${View.rail}${Ansi.dim(Tool.shorten(line, 120))}")
		Ansi.clear_line.concat(lines.map(|line| "${line}\n") |> Str.join_with(""))
	}

	## A change to approve: what it does, then the start of the content.
	preview : Tools.Action -> Str
	preview = |action|
		match action {
			WriteFile(write) => {
				lines = Tool.lines(write.lines)
				size =
					match write.existing {
						New => "new file, ${lines}"
						Replaces(file) => "${lines}, replaces ${file.lines.to_str()}"
					}
				header = tool_line("write", "${write.path}  ${Ansi.dim("(${size})")}")
				content = numbered(write.content, write.lines)
				Str.join_with([header].concat(content), "\n").concat("\n")
			}
			EditFile(edit) => {
				count = edit.count.to_str()
				places = if (edit.count > 1) "  ${Ansi.dim("(${count} places)")}" else ""
				header = tool_line("edit", "${edit.path}:${edit.line.to_str()}${places}")
				removed = marked(edit.old_text, "-", Ansi.red)
				added = marked(edit.new_text, "+", Ansi.green)
				Str.join_with([header].concat(removed).concat(added), "\n").concat("\n")
			}
			DeletePath(deletion) => {
				detail = delete_size(deletion)
				shown = delete_shown(deletion)
				header = tool_line("delete", "${shown}  ${Ansi.dim("(${detail})")}")
				header.concat("\n")
			}
			MovePath(move) => {
				header = tool_line("move", "${move.from} → ${move.to}")
				header.concat("\n")
			}
			RunCommand(command) => {
				lines = Str.split_on(Str.replace_each(command, "\r\n", "\n"), "\n")
				first = lines.first() ?? ""
				rest = lines.drop_first(1).map(|line| "      ${line}")
				header = tool_line("run", first)
				Str.join_with([header].concat(rest), "\n").concat("\n")
			}
			_ => "${doing(action)}\n"
		}

	## The question after a preview; the answer is typed after it.
	approve_prompt : Str
	approve_prompt = {
		option = |key, label| "${View.accent(Ansi.bold("[${key}]"))} ${Ansi.dim(label)}"
		choices = [
			option("y", "yes"),
			option("n", "no"),
			option("a", "always (this session)"),
		]
		"${View.going("allow?")} ${Str.join_with(choices, " ${Ansi.dim("·")} ")} "
	}

	## After n: the reason goes to the model.
	why_prompt : Str
	why_prompt = "${View.going("why deny?")} ${Ansi.dim("(Enter to skip · sent to the model)")} "
}

## The path shown for a deletion: folders get a trailing `/`.
delete_shown = |deletion|
	match deletion.kind {
		File({ lines: _ }) => deletion.path
		Folder({ files: _, folders: _ }) =>
			if (deletion.path.ends_with("/")) deletion.path else "${deletion.path}/"
	}

file_word = |n| if (n == 1) "1 file" else "${n.to_str()} files"

folder_word = |n| if (n == 1) "1 folder" else "${n.to_str()} folders"

## `40 lines` or `12 files, 3 folders` for a deletion preview.
delete_size = |deletion|
	match deletion.kind {
		File({ lines: n }) => Tool.lines(n)
		Folder({ files, folders }) => "${file_word(files)}, ${folder_word(folders)}"
	}

## `▸ reading src/main.roc`, the verb in the accent color.
doing : Tools.Action -> Str
doing = |action| {
	detail =
		match action {
			ReadFile(read) => read.path
			ListDir(listing) => listing.path
			Grep(query) => query.pattern
			FindPath(query) => query.pattern
			RunCommand(path) => path
			WriteFile(w) => w.path
			EditFile(e) => e.path
			DeletePath(deletion) => delete_shown(deletion)
			MovePath(move) => "${move.from} → ${move.to}"
		}
	tool_line(Tools.spec(action).doing, detail)
}

## How a command ended, unless with exit code 0.
status_words : [Exited(I32), Signaled(I32)] -> List(Str)
status_words = |status|
	match status {
		Exited(0) => []
		Exited(code) => ["exit code ${code.to_str()}"]
		Signaled(signal) => ["killed by signal ${signal.to_str()}"]
	}

## The verb for a tool the model called, or its name if nido doesn't know it.
verb : Str -> Str
verb = |name| Tools.find(name).map_ok(|tool| tool.verb) ?? name

tool_line : Str, Str -> Str
tool_line = |word, detail| "${View.accent("▸ ${word}")} ${detail}"

finished_lines : U64
finished_lines = 5

## The kept output for last lines: all of it, or the tail when bytes were cut.
recent_output : RunCommand.Output -> Str
recent_output = |output|
	if output.dropped == 0 {
		output.head.concat(output.tail)
	} else {
		output.tail
	}

## The last `n` lines with text, trimmed at the end.
last_lines : Str, U64 -> List(Str)
last_lines = |output, n| {
	lines =
		Str.split_on(Str.replace_each(output, "\r\n", "\n"), "\n")
			.map(|line| line.trim_end())
			.keep_if(|line| !line.is_empty())
	if (lines.len() > n) lines.drop_first(lines.len() - n) else lines
}

## The first `preview_lines` lines, numbered, and how many more there are.
numbered : Str, U64 -> List(Str)
numbered = |content, count| {
	if count == 0 {
		return ["${View.rail}${Ansi.dim("(empty file)")}"]
	}
	lines = Str.split_on(Str.replace_each(content, "\r\n", "\n"), "\n")
	shown = lines.take_first(min(count, preview_lines))
	width = shown.len().to_str().count_utf8_bytes()
	var $lines = []
	var $n = 0.U64
	for line in shown {
		$n = $n + 1
		number = Str.repeat(" ", width - $n.to_str().count_utf8_bytes()).concat($n.to_str())
		$lines = $lines.append("${View.rail}${Ansi.dim(number)}  ${line}")
	}
	if count > preview_lines {
		rest = count - preview_lines
		$lines = $lines.append("${View.rail}${Ansi.dim("… ${Tool.lines(rest)} more")}")
	}
	$lines
}

## The removed or added lines of an edit, each after `sign`, colored; at most
## `preview_lines`. Empty text (a deletion's new text) shows nothing.
marked : Str, Str, (Str -> Str) -> List(Str)
marked = |text, sign, color| {
	if text.is_empty() {
		return []
	}
	all = Str.split_on(Str.replace_each(text, "\r\n", "\n").drop_suffix("\n"), "\n")
	shown = all.take_first(preview_lines).map(|line| "${View.rail}${color("${sign} ${line}")}")
	if all.len() > preview_lines {
		shown.append("${View.rail}${Ansi.dim("… ${Tool.lines(all.len() - preview_lines)} more")}")
	} else {
		shown
	}
}

preview_lines : U64
preview_lines = 10

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

# Tests

# Calls run without asking: the note follows on the same line; commands end it at once.

read = |path| ReadFile({ path, start_line: 1, end_line: Err(Unset) })

expect ToolView.started(read("src/main.roc")) == "${View.accent("▸ reading")} src/main.roc  "

listing = |path| ListDir({ path, offset: 0 })

expect ToolView.started(listing(".")) == "${View.accent("▸ listing")} .  "

expect ToolView.started(WriteFile({ path: "a.roc", content: "", lines: 0, existing: New })) == "${View.accent("▸ writing")} a.roc  "

expect ToolView.finished(listing("."), "9 entries") == "${Ansi.dim("9 entries")}\n"

grep = Grep({ pattern: "foo", path: ".", include: Err(Unset), offset: 0 })

find = FindPath({ pattern: "**/*.roc", offset: 0 })

expect ToolView.started(grep) == "${View.accent("▸ searching")} foo  "

expect ToolView.finished(grep, "12 matches") == "${Ansi.dim("12 matches")}\n"

expect ToolView.started(find) == "${View.accent("▸ finding")} **/*.roc  "

expect ToolView.finished(find, "3 files") == "${Ansi.dim("3 files")}\n"

expect ToolView.started(RunCommand("ls")) == "${View.accent("▸ running")} ls\n"

expect ToolView.finished(RunCommand("ls"), "") == ""

# Calls that can't run or are skipped show the plain verb; an unknown tool its name.

expect
	ToolView.refused({ id: "c1", name: "write_file", arguments: "{\"path\":\"nido.conf\"}" }, "Path not allowed.")
		== "${View.accent("▸ write")} nido.conf\n${View.rail}${Ansi.dim("Path not allowed.")}\n"

expect
	ToolView.refused({ id: "c1", name: "read_file", arguments: "{\"path\":\"../x\"}" }, "Path not allowed.")
		== "${View.accent("▸ read")} ../x\n${View.rail}${Ansi.dim("Path not allowed.")}\n"

expect ToolView.skipped({ id: "c2", name: "write_file", arguments: "{\"path\":\"b.roc\"}" }) == "${Ansi.dim("▸ skipped write b.roc")}\n"

expect ToolView.skipped({ id: "c2", name: "search", arguments: "todo" }) == "${Ansi.dim("▸ skipped search todo")}\n"

# Previews

write = |content, lines, existing| WriteFile({ path: "a.roc", content, lines, existing })

expect
	ToolView.preview(write("x = 1\n", 1, New))
		== "${View.accent("▸ write")} a.roc  ${Ansi.dim("(new file, 1 line)")}\n${View.rail}${Ansi.dim("1")}  x = 1\n"

expect
	ToolView.preview(write("", 0, Replaces({ lines: 40, crlf: False })))
		== "${View.accent("▸ write")} a.roc  ${Ansi.dim("(0 lines, replaces 40)")}\n${View.rail}${Ansi.dim("(empty file)")}\n"

# Ten lines numbered, padded to the widest number, then how many more.
expect {
	content = Str.join_with(["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l"], "\n")
	shown = Str.split_on(ToolView.preview(write(content, 12, New)), "\n")
	shown.get(1) == Ok("${View.rail}${Ansi.dim(" 1")}  a") and shown.get(10) == Ok("${View.rail}${Ansi.dim("10")}  j") and shown.get(11) == Ok("${View.rail}${Ansi.dim("… 2 lines more")}")
}

# An edit: where, then the old lines in red and the new ones in green.
expect
	ToolView.preview(EditFile({ path: "a.roc", old_text: "x = 1\n", new_text: "x = 2\ny = 3", line: 58, count: 1, text: "" }))
		== "${View.accent("▸ edit")} a.roc:58\n${View.rail}${Ansi.red("- x = 1")}\n${View.rail}${Ansi.green("+ x = 2")}\n${View.rail}${Ansi.green("+ y = 3")}\n"

expect
	ToolView.preview(EditFile({ path: "a.roc", old_text: "foo", new_text: "", line: 3, count: 5, text: "" }))
		== "${View.accent("▸ edit")} a.roc:3  ${Ansi.dim("(5 places)")}\n${View.rail}${Ansi.red("- foo")}\n"

gone_file = |path, lines| DeletePath({
	path,
	kind: File({
		lines,
	}),
})

gone_folder = |path, files, folders| DeletePath({ path, kind: Folder({ files, folders }) })

expect ToolView.preview(gone_file("src/old.roc", 40)) == "${View.accent("▸ delete")} src/old.roc  ${Ansi.dim("(40 lines)")}\n"

expect ToolView.preview(gone_folder("src/old", 12, 3)) == "${View.accent("▸ delete")} src/old/  ${Ansi.dim("(12 files, 3 folders)")}\n"

expect ToolView.preview(MovePath({ from: "src/a.roc", to: "src/b.roc" })) == "${View.accent("▸ move")} src/a.roc → src/b.roc\n"

expect ToolView.started(gone_file("a.roc", 40)) == "${View.accent("▸ deleting")} a.roc  "

expect ToolView.started(MovePath({ from: "a.roc", to: "b.roc" })) == "${View.accent("▸ moving")} a.roc → b.roc  "

expect ToolView.preview(RunCommand("roc test src/main.roc")) == "${View.accent("▸ run")} roc test src/main.roc\n"

expect ToolView.preview(RunCommand("cd src\nls")) == "${View.accent("▸ run")} cd src\n      ls\n"

# Commands

output = |text| { head: text, tail: "", dropped: 0 }

expect ToolView.progress({ ms: 47200, output: output("a\nCompiling src/main.roc\n\n") }) == "${Ansi.clear_line}${View.accent("◌ running")}${Ansi.dim(" · 47s · Compiling src/main.roc")}"

expect ToolView.progress({ ms: 3000, output: output("") }) == "${Ansi.clear_line}${View.accent("◌ running")}${Ansi.dim(" · 3s")}"

expect
	ToolView.ended(Ok({ status: Exited(1), output: output("1\n2\n3\n4\n5\n6\n") }))
		== Ansi.clear_line.concat(["2", "3", "4", "5", "6", "exit code 1"].map(|l| "${View.rail}${Ansi.dim(l)}\n") |> Str.join_with(""))

expect ToolView.ended(Ok({ status: Exited(0), output: output("") })) == Ansi.clear_line

# After bytes were cut, the last lines come from the tail.
expect
	ToolView.ended(Ok({ status: Exited(0), output: { head: "old\n", tail: "a\nb\n", dropped: 10 } }))
		== Ansi.clear_line.concat(["a", "b"].map(|l| "${View.rail}${Ansi.dim(l)}\n") |> Str.join_with(""))

# Approval prompts

key_option = |key, label| "${View.accent(Ansi.bold("[${key}]"))} ${Ansi.dim(label)}"

expect
	ToolView.approve_prompt
		== "${View.going("allow?")} ${key_option("y", "yes")} ${Ansi.dim("·")} ${key_option("n", "no")} ${Ansi.dim("·")} ${key_option("a", "always (this session)")} "

expect ToolView.why_prompt == "${View.going("why deny?")} ${Ansi.dim("(Enter to skip · sent to the model)")} "
