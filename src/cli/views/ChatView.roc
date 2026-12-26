import ./Ansi
import ./Style
import ./ToolView
import ../../agent/Session
import ../../llm/Chat

## What nido prints while the model answers: the status line, the streamed
## text and the usage line; `ToolView` prints the tool calls. Pure.
ChatView :: [].{

	## The text for one event; `thinking` is `Config.Display.thinking`.
	event : [Full, Collapsed], Session.AskEvent -> Str
	event = |thinking, e|
		match e {
			Requested => waiting
			Streamed(before, chunk, thought) =>
				match thinking {
					Full => streamed(before, chunk.delta, chunk.progress)
					Collapsed => collapsed(before, chunk, thought)
				}
			Replied(reply) =>
				match thinking {
					Full => finish(reply)
					Collapsed => collapsed_finish(reply)
				}
			Started(action) => ToolView.started(action)
			Finished(action, note) => ToolView.finished(action, note)
			Refused(call, message) => ToolView.refused(call, message)
			Skipped(call) => ToolView.skipped(call)
			Command(Progress(progress)) => ToolView.progress(progress)
			Command(Ended(outcome)) => ToolView.ended(outcome)
		}

	## The footer after the answer, as a block: total input with the cached part,
	## generated tokens, generation speed when known, turn time, reported cost
	## and the context in use.
	## `└─ 1.2k in (200 cached) · 122 out · 13.3 tok/s · 12s · $0.0123 · ctx …`.
	usage : Try(Session.Usage, [NoTimings]), Try(U64, [Unknown]) -> Str
	usage = |result, context_size|
		match result {
			Err(NoTimings) => ""
			Ok(used) => {
				total_in = used.prompt + used.cached
				read =
					if total_in == 0 {
						[]
					} else {
						cached = if (used.cached == 0) "" else " (${tokens(used.cached)} cached)"
						["${tokens(total_in)} in${cached}"]
					}
				generated = ["${tokens(used.generated)} out"]
				rate =
					match used.generated_ms {
						Ok(ms) => speed(used.generated, ms).map_ok(|s| [s]) ?? []
						Err(Unknown) => []
					}
				cost = cost_parts(used)
				parts = read.concat(generated).concat(rate).concat([duration(used.ms)]).concat(cost)
				context =
					match context_size {
						Ok(size) if size > 0 => {
							share = (used.context * 100 // size).to_str()
							shown = bar(used.context, size, bar_width)
							shown.concat(Ansi.dim(" ${share}% of ${tokens(size)}"))
						}
						_ => Ansi.dim(tokens(used.context))
					}
				prefix = "└─ ${Str.join_with(parts, " · ")} · ctx "
				"\n${Ansi.dim(prefix)}${context}\n"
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
waiting = "\n${Style.going("waiting…")}"

## Until text shows, each event redraws the status line. Once a tool call
## streams in, the status line shows it, after the text and a blank line.
streamed : Chat.Reply, Chat.Delta, Try(Chat.Progress, [NoProgress]) -> Str
streamed = |before, d, progress| {
	after = Chat.apply(before, d)
	if !after.tool_calls.is_empty() {
		text = if (blank(after)) "" else delta(before, d)
		text.concat(tool_status(before, after))
	} else if blank(after) {
		phase(progress)
	} else {
		delta(before, d)
	}
}

## The status line for a streaming tool call: `◌ writing a tool call · write_file · 3.2 kB`.
## A blank line first if text came before the first call.
tool_status : Chat.Reply, Chat.Reply -> Str
tool_status = |before, after| {
	text_first = has_text(after.content.concat(after.reasoning))
	separator = if (before.tool_calls.is_empty() and text_first) "\n\n" else ""
	rest =
		match after.tool_calls.last() {
			Ok(call) if !call.name.is_empty() => {
				bytes = call.arguments.count_utf8_bytes()
				Ansi.dim(" · ${call.name} · ${size(bytes)}")
			}
			_ => ""
		}
	separator.concat(Style.busy_line("writing a tool call", rest))
}

## Until the answer starts, the status line, then one line counting the
## reasoning. It turns into a summary when the answer starts or the step ends.
collapsed : Chat.Reply, Chat.Event, Session.Thought -> Str
collapsed = |before, chunk, thought| {
	after = Chat.apply(before, chunk.delta)
	reasoned = has_text(after.reasoning)
	# The last event of a step has the timings.
	if !after.tool_calls.is_empty() and chunk.timings.is_err() {
		# The reasoning shows only as a status line, which the tool call's replaces.
		text =
			if has_text(after.content) {
				added(before.content, after.reasoning, chunk.delta.content, |t| t)
			} else {
				""
			}
		text.concat(tool_status(before, { ..after, reasoning: "" }))
	} else if has_text(after.content) {
		starts = !has_text(before.content)
		summary =
			if reasoned and starts {
				thought_line("thought", thought)
			} else {
				""
			}
		summary.concat(added(before.content, after.reasoning, chunk.delta.content, |t| t))
	} else if reasoned {
		verb = if (chunk.timings.is_ok()) "thought" else "thinking"
		thought_line(verb, thought)
	} else {
		phase(chunk.progress)
	}
}

## `◌ thinking for 2s · 340 tokens`, or `◇ thought for 12s · 340 tokens` when done.
thought_line : Str, Session.Thought -> Str
thought_line = |verb, { tokens: n, ms }| {
	unit = if (n == 1) "token" else "tokens"
	glyph = if (verb == "thought") "◇" else "◌"
	mark = Style.accent("${glyph} ${verb}")
	rest = Ansi.dim(" for ${(ms // 1000).to_str()}s · ${tokens(n)} ${unit}")
	"${Ansi.clear_line}${mark}${rest}"
}

## Reading the prompt (share of uncached tokens done), or else generating.
phase : Try(Chat.Progress, [NoProgress]) -> Str
phase = |progress|
	match progress {
		Ok({ total, cache, processed }) if processed < total and cache < total => {
			done = if (processed > cache) processed - cache else 0
			pct = (done * 100 // (total - cache)).to_str()
			rest = "${Ansi.dim(" · ")}${bar(done, total - cache, bar_width)} ${Ansi.dim("${pct}%")}"
			Style.busy_line("reading prompt", rest)
		}
		_ => Style.busy_line("thinking…", "")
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

## `840 B`, `3.2 kB`.
size : U64 -> Str
size = |bytes| if (bytes < 1000) "${bytes.to_str()} B" else "${tokens(bytes).drop_suffix("k")} kB"

blank : Chat.Reply -> Bool
blank = |reply| !has_text(reply.reasoning) and !has_text(reply.content)

## More than whitespace.
has_text : Str -> Bool
has_text = |text| !text.trim().is_empty()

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

## The reported turn cost; a zero charged cost falls back to `list_cost` labelled `list`.
cost_parts : Session.Usage -> List(Str)
cost_parts = |used|
	match used.cost {
		Ok(charged) if charged != 0.0 => [money(charged)]
		_ =>
			match used.list_cost {
				Ok(list) => ["${money(list)} list"]
				Err(Unknown) => []
			}
	}

## `$0.0123`: four decimal places.
money : F64 -> Str
money = |amount| {
	units = (amount * 10000.0).round_to_u64_try() ?? 0
	whole = units // 10000
	fraction = units % 10000
	"$${whole.to_str()}.${pad4(fraction)}"
}

pad4 : U64 -> Str
pad4 = |n| {
	text = n.to_str()
	"${Str.repeat("0", 4 - text.count_utf8_bytes())}${text}"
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

bar_width : U64
bar_width = 10

## A progress bar: filled cells in the accent color for `done` of `total`.
## A non-empty share shows at least one filled cell.
bar : U64, U64, U64 -> Str
bar = |done, total, width| {
	filled =
		if total == 0 or done == 0 or width == 0 {
			0
		} else {
			part = if (done > total) total else done
			cells = (part * width + total // 2) // total
			if cells == 0 {
				1
			} else if cells > width {
				width
			} else {
				cells
			}
		}
	on = if (filled == 0) "" else Style.accent(Str.repeat("█", filled))
	off = if (width == filled) "" else Ansi.dim(Str.repeat("░", width - filled))
	on.concat(off)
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

step_timings = |cached, prompt, generated| {
	cached,
	cache_write: Err(Unknown),
	prompt,
	prompt_ms: Ok(1.0),
	generated,
	generated_ms: Ok(1.0),
	cache_discount: Err(Unknown),
	cost: Err(Unknown),
	list_cost: Err(Unknown),
}

usage_record = |generated, generated_ms, prompt, cached, context, cost, list_cost, ms| {
	generated,
	generated_ms,
	prompt,
	cached,
	prompt_ms: Ok(0.0),
	context,
	cost,
	list_cost,
	cache_discount: Err(Unknown),
	ms,
}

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

expect ChatView.event(Full, Requested) == "\n${Style.going("waiting…")}"

expect status(Err(NoProgress)) == "${Ansi.clear_line}${Style.accent("◌ thinking…")}"

expect
	status(Ok({ total: 1335, cache: 0, processed: 819 }))
		== Style.busy_line("reading prompt", "${Ansi.dim(" · ")}${bar(819, 1335, bar_width)} ${Ansi.dim("61%")}")

# The share counts only the uncached tokens.
expect
	status(Ok({ total: 1100, cache: 1000, processed: 1050 }))
		== Style.busy_line("reading prompt", "${Ansi.dim(" · ")}${bar(50, 100, bar_width)} ${Ansi.dim("50%")}")

expect
	status(Ok({ total: 1100, cache: 1000, processed: 0 }))
		== Style.busy_line("reading prompt", "${Ansi.dim(" · ")}${bar(0, 100, bar_width)} ${Ansi.dim("0%")}")

expect status(Ok({ total: 1335, cache: 0, processed: 1335 })) == "${Ansi.clear_line}${Style.accent("◌ thinking…")}"

# A streaming tool call: its name and size in the status line.
expect {
	before = { content: "", reasoning: " ", tool_calls: [{ id: "c1", name: "list_dir", arguments: "" }] }
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "{}" }] }
	ChatView.event(Full, Streamed(before, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Style.accent("◌ writing a tool call")}${Ansi.dim(" · list_dir · 2 B")}"
}

# The first piece may come without the name.
expect {
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "c1", name: "", arguments: "" }] }
	ChatView.event(Full, Streamed(Chat.empty, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Style.accent("◌ writing a tool call")}"
}

# After text, a blank line comes first, and only once.
expect {
	text = { content: "", reasoning: "Let me write it.", tool_calls: [] }
	first = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "c1", name: "write_file", arguments: Str.repeat("x", 3200) }] }
	ChatView.event(Full, Streamed(text, { delta: first, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "\n\n${Ansi.clear_line}${Style.accent("◌ writing a tool call")}${Ansi.dim(" · write_file · 3.2 kB")}"
}

expect {
	before = { content: "", reasoning: "Let me write it.", tool_calls: [{ id: "c1", name: "write_file", arguments: "{" }] }
	more = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "\"" }] }
	ChatView.event(Full, Streamed(before, { delta: more, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Style.accent("◌ writing a tool call")}${Ansi.dim(" · write_file · 2 B")}"
}

# The step ends: the tool call's status line goes.
expect ChatView.event(Full, Replied({ content: "", reasoning: "Hm", tool_calls: [{ id: "c1", name: "write_file", arguments: "{}" }] })) == Ansi.clear_line

# Collapsed thinking

# What collapsed mode prints for an event with this delta after `before`.
folded = |before, d, timings, thought| ChatView.event(Collapsed, Streamed(before, { delta: d, progress: Err(NoProgress), timings }, thought))

said = |reasoning, content| { content, reasoning, tool_calls: [] }

expect folded(Chat.empty, no_text, Err(NoTimings), none) == "${Ansi.clear_line}${Style.accent("◌ thinking…")}"

expect folded(said("Hm", ""), said(" so", ""), Err(NoTimings), { tokens: 340, ms: 2400 }) == "${Ansi.clear_line}${Style.accent("◌ thinking")}${Ansi.dim(" for 2s · 340 tokens")}"

expect folded(Chat.empty, said("Hm", ""), Err(NoTimings), { tokens: 1, ms: 0 }) == "${Ansi.clear_line}${Style.accent("◌ thinking")}${Ansi.dim(" for 0s · 1 token")}"

# The answer starts: the line becomes a summary, then a blank line.
expect folded(said("Hm", "\n"), said("", "Hi"), Err(NoTimings), { tokens: 1200, ms: 12900 }) == "${Ansi.clear_line}${Style.accent("◇ thought")}${Ansi.dim(" for 12s · 1.2k tokens")}\n\nHi"

expect folded(said("Hm", "Hi"), said("", " there"), Err(NoTimings), none) == " there"

# A step that ends in tool calls: the last event has the timings.
expect folded(said("Hm", ""), no_text, Ok(step_timings(0, 9, 40)), { tokens: 38, ms: 3100 }) == "${Ansi.clear_line}${Style.accent("◇ thought")}${Ansi.dim(" for 3s · 38 tokens")}"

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
	folded(before, d, Err(NoTimings), { tokens: 5, ms: 900 }) == "${Ansi.clear_line}${Style.accent("◌ writing a tool call")}${Ansi.dim(" · write_file · 2 B")}"
}

expect {
	before = { content: "", reasoning: "Hm", tool_calls: [{ id: "c1", name: "write_file", arguments: "{}" }] }
	folded(before, no_text, Ok(step_timings(0, 9, 40)), { tokens: 5, ms: 3100 }) == "${Ansi.clear_line}${Style.accent("◇ thought")}${Ansi.dim(" for 3s · 5 tokens")}"
}

# The size of a streaming tool call.
expect size(999) == "999 B"

expect size(3249) == "3.2 kB"

# The progress bar

expect bar(0, 100, 10) == Ansi.dim("░░░░░░░░░░")

expect bar(2, 100, 10) == "${Style.accent("█")}${Ansi.dim("░░░░░░░░░")}"

expect bar(61, 100, 10) == "${Style.accent("██████")}${Ansi.dim("░░░░")}"

expect bar(100, 100, 10) == Style.accent("██████████")

expect bar(1, 0, 10) == Ansi.dim("░░░░░░░░░░")

# Tool calls come from ToolView.
listing = ListDir({ path: ".", offset: 0 })

expect ChatView.event(Full, Started(listing)) == ToolView.started(listing)

no_output = { head: "", tail: "", dropped: 0 }

expect ChatView.event(Full, Command(Progress({ ms: 3000, output: no_output }))) == ToolView.progress({ ms: 3000, output: no_output })

# Usage

expect
	ChatView.usage(Ok(usage_record(250, Ok(20000.0), 1030, 0, 1280, Err(Unknown), Err(Unknown), 12400)), Ok(32768))
		== "\n${Ansi.dim("└─ 1.0k in · 250 out · 12.5 tok/s · 12s · ctx ")}${bar(1280, 32768, bar_width)}${Ansi.dim(" 3% of 32.8k")}\n"

# A fully cached prompt has no input; the context size may be unknown.
expect
	ChatView.usage(Ok(usage_record(20, Ok(1195.387), 0, 0, 842, Err(Unknown), Err(Unknown), 125000)), Err(Unknown))
		== "\n${Ansi.dim("└─ 20 out · 16.7 tok/s · 2m 05s · ctx ")}${Ansi.dim("842")}\n"

# Total input includes the cached part in parentheses.
expect
	ChatView.usage(Ok(usage_record(50, Ok(10000.0), 800, 200, 1050, Err(Unknown), Err(Unknown), 12000)), Err(Unknown))
		== "\n${Ansi.dim("└─ 1.0k in (200 cached) · 50 out · 5.0 tok/s · 12s · ctx ")}${Ansi.dim(tokens(1050))}\n"

# Unknown generation time omits tok/s.
expect
	ChatView.usage(Ok(usage_record(20, Err(Unknown), 100, 0, 120, Err(Unknown), Err(Unknown), 3000)), Err(Unknown))
		== "\n${Ansi.dim("└─ 100 in · 20 out · 3s · ctx ")}${Ansi.dim("120")}\n"

# Reported charged cost, and Go's list cost when the charge is zero.
expect
	ChatView.usage(Ok(usage_record(10, Ok(1000.0), 100, 0, 110, Ok(0.0123), Ok(0.0246), 2000)), Err(Unknown))
		== "\n${Ansi.dim("└─ 100 in · 10 out · 10.0 tok/s · 2s · $0.0123 · ctx ")}${Ansi.dim("110")}\n"

expect
	ChatView.usage(Ok(usage_record(10, Ok(1000.0), 100, 0, 110, Ok(0.0), Ok(0.0123), 2000)), Err(Unknown))
		== "\n${Ansi.dim("└─ 100 in · 10 out · 10.0 tok/s · 2s · $0.0123 list · ctx ")}${Ansi.dim("110")}\n"

expect money(0.0024) == "$0.0024"

expect money(0.5) == "$0.5000"

expect duration(59999) == "59s"

expect duration(60000) == "1m 00s"

expect ChatView.usage(Err(NoTimings), Ok(32768)) == ""
