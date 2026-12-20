import ./Ansi
import ./View
import ../agent/Session
import ../agent/Tools
import ../agent/tools/RunCommand
import ../llm/Chat

## What nido prints while the model answers: the status line, the streamed
## text, tool calls and the usage line. Pure. Like everything nido prints,
## each block (reasoning, answer, a step's tool calls, the usage line) starts
## with a blank line and ends at the start of a line; a status line stands
## where the next block's first line will be.
ChatView :: [].{

	## What `/setup` changes here. `statistics` shows the usage line after an answer.
	Display : { statistics : Bool, thinking : [Full, Collapsed] }

	## `Collapsed` shows the reasoning as one line that counts.
	event : [Full, Collapsed], Session.AskEvent -> Str
	event = |thinking, e|
		match e {
			Thinking => waiting
			Streamed(before, ev, thought) =>
				match thinking {
					Full => streamed(before, ev.delta, ev.progress)
					Collapsed => collapsed(before, ev, thought)
				}
			Replied(reply) =>
				match thinking {
					Full => finish(reply)
					Collapsed => collapsed_finish(reply)
				}
			# The note follows on the same line, except for commands, which show output.
			Ran(Run(command)) => "${ran(Run(command))}\n"
			Ran(action) => ran(action)
			Performed(Run(_), _) => ""
			Performed(_, note) => "  ${Ansi.dim(note)}\n"
			Refused(call, message) => "${refused(call)}\n  ${Ansi.dim(message)}\n"
			Skipped(call) => "${skipped(call)}\n"
			Command(Running(progress)) => running(progress)
			Command(Finished(outcome)) => finished(outcome)
		}

	## A change to approve: what it does, then the start of the content.
	preview : Tools.Action -> Str
	preview = |action|
		match action {
			Write(w) => {
				size =
					match w.existing {
						New => "new file, ${lines_text(w.lines)}"
						Replaces(file) => "${lines_text(w.lines)}, replaces ${file.lines.to_str()}"
					}
				header = "${View.accent("› write")} ${w.path}  ${Ansi.dim("(${size})")}"
				Str.join_with([header].concat(numbered(w.content, w.lines)), "\n").concat("\n")
			}
			Edit(e) => {
				places = if (e.count > 1) "  ${Ansi.dim("(${e.count.to_str()} places)")}" else ""
				header = "${View.accent("› edit")} ${e.path}:${e.line.to_str()}${places}"
				lines = [header].concat(marked(e.old_text, "-", Ansi.red)).concat(marked(e.new_text, "+", Ansi.green))
				Str.join_with(lines, "\n").concat("\n")
			}
			Run(command) => {
				lines = Str.split_on(Str.replace_each(command, "\r\n", "\n"), "\n")
				first = lines.first() ?? ""
				rest = lines.drop_first(1).map(|line| "      ${line}")
				Str.join_with(["${View.accent("› run")}  ${first}"].concat(rest), "\n").concat("\n")
			}
			_ => "${ran(action)}\n"
		}

	## The question after a preview; the answer is typed after it.
	approve_prompt : Str
	approve_prompt = "${View.accent("allow?")} ${Ansi.dim("y yes · n no · a always (this session)")} "

	## After n: the reason goes to the model.
	why_prompt : Str
	why_prompt = "${View.accent("why?")} ${Ansi.dim("(Enter to skip)")} "

	## One dim line after the answer, as a block: tokens read and generated,
	## the generation speed, the turn's time and the context in use.
	## `1.2k in · 122 out · 13.3 tok/s · 12s · context 2% of 32.8k`.
	usage : Try(Session.Usage, [NoTimings]), Try(U64, [Unknown]) -> Str
	usage = |result, context_size|
		match result {
			Err(NoTimings) => ""
			Ok(u) => {
				read = if (u.prompt == 0) [] else ["${tokens(u.prompt)} in"]
				generated = ["${tokens(u.generated)} out"]
				rate = speed(u.generated, u.generated_ms).map_ok(|s| [s]) ?? []
				context =
					match context_size {
						Ok(size) if size > 0 => "context ${(u.context * 100 // size).to_str()}% of ${tokens(size)}"
						_ => "context ${tokens(u.context)}"
					}
				parts = read.concat(generated).concat(rate).concat([duration(u.ms), context])
				"\n${Ansi.dim(Str.join_with(parts, " · "))}\n"
			}
		}

	interrupted : Str
	interrupted = Ansi.dim("Interrupted.")

	stopped : Str
	stopped = "Stopped: the model kept calling tools after the step limit."
}

## A blank line, then the status line. The first text replaces only the
## status line, so the blank line separates the steps.
waiting : Str
waiting = "\n${Ansi.dim("waiting…")}"

## Until text shows, each event redraws the status line. Once a tool call
## streams in, the status line shows it, after the text and a blank line.
streamed : Chat.Reply, Chat.Delta, Try(Chat.Progress, [NoProgress]) -> Str
streamed = |before, d, progress| {
	after = Chat.apply(before, d)
	if !after.tool_calls.is_empty() {
		text = if (blank(after)) "" else delta(before, d)
		text.concat(tool_status(before, after))
	} else if blank(after) {
		status_line(phase(progress))
	} else {
		delta(before, d)
	}
}

## The status line for a streaming tool call: `writing a tool call · write_file · 3.2 kB`.
## A blank line first if text came before the first call.
tool_status : Chat.Reply, Chat.Reply -> Str
tool_status = |before, after| {
	separator = if (before.tool_calls.is_empty() and has_text(after.content.concat(after.reasoning))) "\n\n" else ""
	parts =
		match after.tool_calls.last() {
			Ok(call) if !call.name.is_empty() => ["writing a tool call", call.name, size(call.arguments.count_utf8_bytes())]
			_ => ["writing a tool call"]
		}
	separator.concat(status_line(Str.join_with(parts, " · ")))
}

## Until the answer starts, the status line, then one line counting the
## reasoning. It turns into a summary when the answer starts or the step ends.
collapsed : Chat.Reply, Chat.Event, Session.Thought -> Str
collapsed = |before, ev, thought| {
	after = Chat.apply(before, ev.delta)
	reasoned = has_text(after.reasoning)
	# The last event of a step has the timings.
	if !after.tool_calls.is_empty() and ev.timings.is_err() {
		# The reasoning shows only as a status line, which the tool call's replaces.
		text = if (has_text(after.content)) added(before.content, after.reasoning, ev.delta.content, |t| t) else ""
		text.concat(tool_status(before, { ..after, reasoning: "" }))
	} else if has_text(after.content) {
		starts = !has_text(before.content)
		summary = if (reasoned and starts) status_line(thought_line("thought", thought)) else ""
		summary.concat(added(before.content, after.reasoning, ev.delta.content, |text| text))
	} else if reasoned {
		verb = if (ev.timings.is_ok()) "thought" else "thinking"
		status_line(thought_line(verb, thought))
	} else {
		status_line(phase(ev.progress))
	}
}

## `thinking for 2s · 340 tokens`.
thought_line : Str, Session.Thought -> Str
thought_line = |verb, { tokens: n, ms }| {
	unit = if (n == 1) "token" else "tokens"
	"${verb} for ${(ms // 1000).to_str()}s · ${tokens(n)} ${unit}"
}

## Reading the prompt (share of uncached tokens done), or else generating.
phase : Try(Chat.Progress, [NoProgress]) -> Str
phase = |progress|
	match progress {
		Ok({ total, cache, processed }) if processed < total and cache < total => {
			done = if (processed > cache) processed - cache else 0
			"reading prompt · ${(done * 100 // (total - cache)).to_str()}%"
		}
		_ => "thinking…"
	}

## Reasoning dimmed, then a blank line, then the answer. Leading whitespace
## is dropped; trailing whitespace waits until more text follows.
delta : Chat.Reply, Chat.Delta -> Str
delta = |before, d| {
	reasoning = added(before.reasoning, before.content, d.reasoning, Ansi.dim)
	content = added(before.content, before.reasoning.concat(d.reasoning), d.content, |text| text)
	reasoning.concat(content)
}

## End the text's line. Tool calls follow on the status line (after a blank
## line). Without text or calls, the status line and the blank line above it
## go, so the next block brings its own.
finish : Chat.Reply -> Str
finish = |reply|
	if !reply.tool_calls.is_empty() {
		Ansi.clear_line
	} else if blank(reply) {
		Ansi.clear_line.concat(Ansi.up)
	} else {
		"\n"
	}

## A summary line without an answer stays; tool calls follow after a blank line.
collapsed_finish : Chat.Reply -> Str
collapsed_finish = |reply|
	if has_text(reply.reasoning) and !has_text(reply.content) {
		if (reply.tool_calls.is_empty()) "\n" else "\n\n"
	} else {
		finish(reply)
	}

## A call that runs without asking: `› reading src/main.roc`, the verb in the accent color.
ran : Tools.Action -> Str
ran = |action| {
	detail =
		match action {
			Read(path) | Listing(path) | Run(path) => path
			Write(w) => w.path
			Edit(e) => e.path
		}
	doing = Tools.find(Tools.name(action)).map_ok(|tool| tool.doing) ?? Tools.name(action)
	tool_line(doing, detail)
}

## A call that can't run, as the model sent it: `› write nido.conf`.
refused : Chat.ToolCall -> Str
refused = |call| {
	s = Tools.summary(call)
	tool_line(verb_of(s.tool), s.detail)
}

## A call not run because the user denied an earlier one: `› skipped write a.roc`, dim.
skipped : Chat.ToolCall -> Str
skipped = |call| {
	s = Tools.summary(call)
	Ansi.dim("› skipped ${verb_of(s.tool)} ${s.detail}")
}

## The verb for a tool the model called, or its name if nido doesn't know it.
verb_of : Str -> Str
verb_of = |name| Tools.find(name).map_ok(|tool| tool.verb) ?? name

## The status line while a command runs: `running · 47s · Compiling src/main.roc…`.
running : { ms : U64, output : Str } -> Str
running = |{ ms, output }| {
	seconds = "${(ms // 1000).to_str()}s"
	parts =
		match last_lines(output, 1) {
			[line] => ["running", seconds, shortened(line, 60)]
			_ => ["running", seconds]
		}
	status_line(Str.join_with(parts, " · "))
}

## After a command: its last lines dimmed, and how it ended unless with exit code 0.
finished : RunCommand.Outcome -> Str
finished = |outcome| {
	(output, ending) =
		match outcome {
			Ok({ status: Exited(0), output: o }) => (o, [])
			Ok({ status: Exited(code), output: o }) => (o, ["exit code ${code.to_str()}"])
			Ok({ status: Signaled(signal), output: o }) => (o, ["killed by signal ${signal.to_str()}"])
			Err(TimedOut(o)) => (o, ["stopped after ${(RunCommand.timeout_ms // 60000).to_str()} minutes"])
			Err(Stopped(o)) => (o, [])
			Err(Failed(message)) => ("", ["could not run: ${message}"])
		}
	lines = last_lines(output, finished_lines).concat(ending).map(|line| Ansi.dim("  ${shortened(line, 120)}"))
	Ansi.clear_line.concat(lines.map(|line| "${line}\n") |> Str.join_with(""))
}

finished_lines : U64
finished_lines = 5

## The last `n` lines with text, trimmed at the end.
last_lines : Str, U64 -> List(Str)
last_lines = |output, n| {
	lines = Str.split_on(Str.replace_each(output, "\r\n", "\n"), "\n").map(|line| line.trim_end()).keep_if(|line| !line.is_empty())
	if (lines.len() > n) lines.drop_first(lines.len() - n) else lines
}

## At most `max` bytes, cut at a character, with `…` if cut.
shortened : Str, U64 -> Str
shortened = |text, max|
	if text.count_utf8_bytes() <= max {
		text
	} else {
		"${Str.from_utf8_lossy(text.to_utf8().take_first(max)).drop_suffix("\u(fffd)")}…"
	}

tool_line : Str, Str -> Str
tool_line = |verb, detail| "${View.accent("› ${verb}")} ${detail}"

## The first `preview_lines` lines, numbered, and how many more there are.
numbered : Str, U64 -> List(Str)
numbered = |content, count| {
	if count == 0 {
		return [Ansi.dim("  (empty file)")]
	}
	shown = Str.split_on(Str.replace_each(content, "\r\n", "\n"), "\n").take_first(min(count, preview_lines))
	width = shown.len().to_str().count_utf8_bytes()
	var $lines = []
	var $n = 0.U64
	for line in shown {
		$n = $n + 1
		number = Str.repeat(" ", width - $n.to_str().count_utf8_bytes()).concat($n.to_str())
		$lines = $lines.append("  ${Ansi.dim(number)}  ${line}")
	}
	if count > preview_lines {
		rest = count - preview_lines
		$lines = $lines.append(Ansi.dim("  … ${lines_text(rest)} more"))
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
	shown = all.take_first(preview_lines).map(|line| "  ${color("${sign} ${line}")}")
	if all.len() > preview_lines {
		shown.append(Ansi.dim("  … ${lines_text(all.len() - preview_lines)} more"))
	} else {
		shown
	}
}

preview_lines : U64
preview_lines = 10

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

lines_text : U64 -> Str
lines_text = |n| if (n == 1) "1 line" else "${n.to_str()} lines"

## `840 B`, `3.2 kB`.
size : U64 -> Str
size = |bytes| if (bytes < 1000) "${bytes.to_str()} B" else "${tokens(bytes).drop_suffix("k")} kB"

blank : Chat.Reply -> Bool
blank = |reply| !has_text(reply.reasoning) and !has_text(reply.content)

## More than whitespace.
has_text : Str -> Bool
has_text = |text| !text.trim().is_empty()

## Replaces the line the cursor is on with dim text.
status_line : Str -> Str
status_line = |text| Ansi.clear_line.concat(Ansi.dim(text))

## The new visible part of one kind of text once `piece` is added to `old`.
## If the `other` kind has text, a blank line separates them.
added : Str, Str, Str, (Str -> Str) -> Str
added = |old, other, piece, style| {
	shown = old.trim()
	now = old.concat(piece).trim()
	if now == shown {
		""
	} else if shown.is_empty() {
		separator = if (other.trim().is_empty()) Ansi.clear_line else "\n\n"
		separator.concat(style(now))
	} else {
		style(now.drop_prefix(shown))
	}
}

## `12.5 tok/s`, unless no time passed.
speed : U64, F64 -> Try(Str, [NoTime])
speed = |count, ms|
	if ms <= 0 {
		Err(NoTime)
	} else {
		tenths = (count.to_f64() * 10000 / ms).round_to_u64_try() ?? 0
		Ok("${(tenths // 10).to_str()}.${(tenths % 10).to_str()} tok/s")
	}

## `12s`, `2m 05s`.
duration : U64 -> Str
duration = |ms| {
	seconds = ms // 1000
	if seconds < 60 {
		"${seconds.to_str()}s"
	} else {
		rest = seconds % 60
		pad = if (rest < 10) "0" else ""
		"${(seconds // 60).to_str()}m ${pad}${rest.to_str()}s"
	}
}

## `842`, `32.8k`.
tokens : U64 -> Str
tokens = |n|
	if n < 1000 {
		n.to_str()
	} else {
		hundreds = (n.to_f64() / 100).round_to_u64_try() ?? 0
		"${(hundreds // 10).to_str()}.${(hundreds % 10).to_str()}k"
	}

# Tests

# The text printed for a reply that arrives in these (reasoning, content) pieces.
printed = |pieces| {
	var $reply = Chat.empty
	var $out = ""
	for (reasoning, content) in pieces {
		d = { content, reasoning, tool_calls: [] }
		$out = $out.concat(delta($reply, d))
		$reply = Chat.apply($reply, d)
	}
	$out.concat(finish($reply))
}

no_text = { content: "", reasoning: "", tool_calls: [] }

# The status line after an event with nothing shown yet.
status = |progress| ChatView.event(Full, Streamed(Chat.empty, { delta: no_text, progress, timings: Err(NoTimings) }, none))

none = { tokens: 0, ms: 0 }

# Streamed text

expect printed([("", " Hi."), ("", " ")]) == "${Ansi.clear_line}Hi.\n"

expect printed([(" Let me", ""), (" look.\n", "")]) == "${Ansi.clear_line}${Ansi.dim("Let me")}${Ansi.dim(" look.")}\n"

expect printed([("Greet.", ""), ("\n\n", ""), ("", "\n"), ("", "Hi"), ("", " there.")]) == "${Ansi.clear_line}${Ansi.dim("Greet.")}\n\nHi there.\n"

# Trailing whitespace is printed once more text follows.
expect printed([("", "a\n"), ("", "\nb")]) == "${Ansi.clear_line}a\n\nb\n"

# Nothing came: the status line and the blank line above it go.
expect printed([("\n", ""), ("", "")]) == "${Ansi.clear_line}${Ansi.up}"

expect printed([]) == "${Ansi.clear_line}${Ansi.up}"

expect ChatView.event(Full, Replied(Chat.empty)) == "${Ansi.clear_line}${Ansi.up}"

expect ChatView.event(Full, Streamed(Chat.empty, { delta: { content: "Hi", reasoning: "", tool_calls: [] }, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}Hi"

# Status line

expect status(Err(NoProgress)) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

expect status(Ok({ total: 1335, cache: 0, processed: 819 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 61%")}"

# The share counts only the uncached tokens.
expect status(Ok({ total: 1100, cache: 1000, processed: 1050 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 50%")}"

expect status(Ok({ total: 1100, cache: 1000, processed: 0 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 0%")}"

expect status(Ok({ total: 1335, cache: 0, processed: 1335 })) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

# A streaming tool call: its name and size in the status line.
expect {
	before = { content: "", reasoning: " ", tool_calls: [{ id: "c1", name: "list_dir", arguments: "" }] }
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "{}" }] }
	ChatView.event(Full, Streamed(before, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Ansi.dim("writing a tool call · list_dir · 2 B")}"
}

# The first piece may come without the name.
expect {
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "c1", name: "", arguments: "" }] }
	ChatView.event(Full, Streamed(Chat.empty, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Ansi.dim("writing a tool call")}"
}

# After text, a blank line comes first, and only once.
expect {
	text = { content: "", reasoning: "Let me write it.", tool_calls: [] }
	first = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "c1", name: "write_file", arguments: Str.repeat("x", 3200) }] }
	ChatView.event(Full, Streamed(text, { delta: first, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "\n\n${Ansi.clear_line}${Ansi.dim("writing a tool call · write_file · 3.2 kB")}"
}

expect {
	before = { content: "", reasoning: "Let me write it.", tool_calls: [{ id: "c1", name: "write_file", arguments: "{" }] }
	more = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "\"" }] }
	ChatView.event(Full, Streamed(before, { delta: more, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Ansi.dim("writing a tool call · write_file · 2 B")}"
}

# The step ends: the tool call's status line goes.
expect ChatView.event(Full, Replied({ content: "", reasoning: "Hm", tool_calls: [{ id: "c1", name: "write_file", arguments: "{}" }] })) == Ansi.clear_line

# Collapsed thinking

# What collapsed mode prints for an event with this delta after `before`.
folded = |before, d, timings, thought| ChatView.event(Collapsed, Streamed(before, { delta: d, progress: Err(NoProgress), timings }, thought))

said = |reasoning, content| { content, reasoning, tool_calls: [] }

expect folded(Chat.empty, no_text, Err(NoTimings), none) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

expect folded(said("Hm", ""), said(" so", ""), Err(NoTimings), { tokens: 340, ms: 2400 }) == "${Ansi.clear_line}${Ansi.dim("thinking for 2s · 340 tokens")}"

expect folded(Chat.empty, said("Hm", ""), Err(NoTimings), { tokens: 1, ms: 0 }) == "${Ansi.clear_line}${Ansi.dim("thinking for 0s · 1 token")}"

# The answer starts: the line becomes a summary, then a blank line.
expect folded(said("Hm", "\n"), said("", "Hi"), Err(NoTimings), { tokens: 1200, ms: 12900 }) == "${Ansi.clear_line}${Ansi.dim("thought for 12s · 1.2k tokens")}\n\nHi"

expect folded(said("Hm", "Hi"), said("", " there"), Err(NoTimings), none) == " there"

# A step that ends in tool calls: the last event has the timings.
expect folded(said("Hm", ""), no_text, Ok({ cached: 0, prompt: 9, prompt_ms: 1.0, generated: 40, generated_ms: 1.0 }), { tokens: 38, ms: 3100 }) == "${Ansi.clear_line}${Ansi.dim("thought for 3s · 38 tokens")}"

expect ChatView.event(Collapsed, Replied(said("Hm", ""))) == "\n"

expect ChatView.event(Collapsed, Replied(said("Hm", "Hi"))) == "\n"

expect ChatView.event(Collapsed, Replied(Chat.empty)) == "${Ansi.clear_line}${Ansi.up}"

# A summary, then a blank line before the tool calls.
expect ChatView.event(Collapsed, Replied({ content: "", reasoning: "Hm", tool_calls: [{ id: "c1", name: "list_dir", arguments: "{}" }] })) == "\n\n"

# Without reasoning, the answer shows as in full mode.
expect folded(Chat.empty, said("", "Hi"), Err(NoTimings), none) == "${Ansi.clear_line}Hi"

# Collapsed: the tool call's status line replaces the reasoning's, which
# comes back as the summary with the step's last event.
expect {
	before = said("Hm", "")
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "c1", name: "write_file", arguments: "{}" }] }
	folded(before, d, Err(NoTimings), { tokens: 5, ms: 900 }) == "${Ansi.clear_line}${Ansi.dim("writing a tool call · write_file · 2 B")}"
}

expect {
	before = { content: "", reasoning: "Hm", tool_calls: [{ id: "c1", name: "write_file", arguments: "{}" }] }
	folded(before, no_text, Ok({ cached: 0, prompt: 9, prompt_ms: 1.0, generated: 40, generated_ms: 1.0 }), { tokens: 5, ms: 3100 }) == "${Ansi.clear_line}${Ansi.dim("thought for 3s · 5 tokens")}"
}

# Tool calls

expect ran(Read("src/main.roc")) == "${View.accent("› reading")} src/main.roc"

# The note follows on the same line; commands end it at once.
expect ChatView.event(Full, Ran(Listing("."))) == "${View.accent("› listing")} ."

expect ChatView.event(Full, Performed(Listing("."), "9 entries")) == "  ${Ansi.dim("9 entries")}\n"

expect ChatView.event(Full, Ran(Run("ls"))) == "${View.accent("› running")} ls\n"

expect ChatView.event(Full, Performed(Run("ls"), "")) == ""

expect
	ChatView.event(Full, Refused({ id: "c1", name: "write_file", arguments: "{\"path\":\"nido.conf\"}" }, "Path not allowed."))
		== "${View.accent("› write")} nido.conf\n  ${Ansi.dim("Path not allowed.")}\n"

expect ChatView.event(Full, Skipped({ id: "c2", name: "write_file", arguments: "{\"path\":\"b.roc\"}" })) == "${Ansi.dim("› skipped write b.roc")}\n"

# A refused call shows the plain verb, whatever the tool; an unknown tool its name.
expect refused({ id: "c1", name: "read_file", arguments: "{\"path\":\"../x\"}" }) == "${View.accent("› read")} ../x"

expect ran(Write({ path: "a.roc", content: "", lines: 0, existing: New })) == "${View.accent("› writing")} a.roc"

expect skipped({ id: "c2", name: "search", arguments: "todo" }) == Ansi.dim("› skipped search todo")

# Previews

write = |content, lines, existing| Write({ path: "a.roc", content, lines, existing })

expect
	ChatView.preview(write("x = 1\n", 1, New))
		== "${View.accent("› write")} a.roc  ${Ansi.dim("(new file, 1 line)")}\n  ${Ansi.dim("1")}  x = 1\n"

expect
	ChatView.preview(write("", 0, Replaces({ lines: 40, crlf: False })))
		== "${View.accent("› write")} a.roc  ${Ansi.dim("(0 lines, replaces 40)")}\n${Ansi.dim("  (empty file)")}\n"

# Ten lines numbered, padded to the widest number, then how many more.
expect {
	content = Str.join_with(["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l"], "\n")
	shown = Str.split_on(ChatView.preview(write(content, 12, New)), "\n")
	shown.get(1) == Ok("  ${Ansi.dim(" 1")}  a") and shown.get(10) == Ok("  ${Ansi.dim("10")}  j") and shown.get(11) == Ok(Ansi.dim("  … 2 lines more"))
}

# An edit: where, then the old lines in red and the new ones in green.
expect
	ChatView.preview(Edit({ path: "a.roc", old_text: "x = 1\n", new_text: "x = 2\ny = 3", line: 58, count: 1, text: "" }))
		== "${View.accent("› edit")} a.roc:58\n  ${Ansi.red("- x = 1")}\n  ${Ansi.green("+ x = 2")}\n  ${Ansi.green("+ y = 3")}\n"

expect
	ChatView.preview(Edit({ path: "a.roc", old_text: "foo", new_text: "", line: 3, count: 5, text: "" }))
		== "${View.accent("› edit")} a.roc:3  ${Ansi.dim("(5 places)")}\n  ${Ansi.red("- foo")}\n"

expect ChatView.preview(Run("roc test src/main.roc")) == "${View.accent("› run")}  roc test src/main.roc\n"

expect ChatView.preview(Run("cd src\nls")) == "${View.accent("› run")}  cd src\n      ls\n"

# Commands

expect ChatView.event(Full, Command(Running({ ms: 47200, output: "a\nCompiling src/main.roc\n\n" }))) == "${Ansi.clear_line}${Ansi.dim("running · 47s · Compiling src/main.roc")}"

expect ChatView.event(Full, Command(Running({ ms: 3000, output: "" }))) == "${Ansi.clear_line}${Ansi.dim("running · 3s")}"

expect
	ChatView.event(Full, Command(Finished(Ok({ status: Exited(1), output: "1\n2\n3\n4\n5\n6\n" }))))
		== Ansi.clear_line.concat(["2", "3", "4", "5", "6", "exit code 1"].map(|l| "${Ansi.dim("  ${l}")}\n") |> Str.join_with(""))

expect ChatView.event(Full, Command(Finished(Ok({ status: Exited(0), output: "" })))) == Ansi.clear_line

expect shortened("abcdef", 3) == "abc…"

expect size(999) == "999 B"

expect size(3249) == "3.2 kB"

# Usage

expect
	ChatView.usage(Ok({ generated: 250, generated_ms: 20000.0, prompt: 1030, prompt_ms: 200.0, context: 1280, ms: 12400 }), Ok(32768))
		== "\n${Ansi.dim("1.0k in · 250 out · 12.5 tok/s · 12s · context 3% of 32.8k")}\n"

# A fully cached prompt has no input; the context size may be unknown.
expect
	ChatView.usage(Ok({ generated: 20, generated_ms: 1195.387, prompt: 0, prompt_ms: 0.0, context: 842, ms: 125000 }), Err(Unknown))
		== "\n${Ansi.dim("20 out · 16.7 tok/s · 2m 05s · context 842")}\n"

expect duration(59999) == "59s"

expect duration(60000) == "1m 00s"

expect ChatView.usage(Err(NoTimings), Ok(32768)) == ""
