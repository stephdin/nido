import ./Ansi
import ./View
import ../agent/Session
import ../agent/Tools
import ../llm/Chat

## What nido prints while the model answers: the status line, the streamed
## text, tool calls and the usage line. Pure.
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
			ToolCall(call) => "${tool_call(call)}\n"
		}

	## One dim line after the answer: input, output and context.
	usage : Try(Session.Usage, [NoTimings]), Try(U64, [Unknown]) -> Str
	usage = |result, context_size|
		match result {
			Err(NoTimings) => ""
			Ok(u) => {
				read = if (u.prompt == 0) [] else ["input ${u.prompt.to_str()} tokens${speed(u.prompt, u.prompt_ms)}"]
				generated = "output ${u.generated.to_str()} tokens${speed(u.generated, u.generated_ms)}"
				context =
					match context_size {
						Ok(size) if size > 0 => "context ${tokens(u.context)} of ${tokens(size)} (${(u.context * 100 // size).to_str()}%)"
						_ => "context ${tokens(u.context)}"
					}
				"${Ansi.dim(Str.join_with(read.concat([generated, context]), " · "))}\n\n"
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

## Until text shows, each event redraws the status line.
streamed : Chat.Reply, Chat.Delta, Try(Chat.Progress, [NoProgress]) -> Str
streamed = |before, d, progress|
	if blank(Chat.apply(before, d)) {
		status_line(phase(progress))
	} else {
		delta(before, d)
	}

## Until the answer starts, the status line, then one line counting the
## reasoning. It turns into a summary when the answer starts or the step ends.
collapsed : Chat.Reply, Chat.Event, Session.Thought -> Str
collapsed = |before, ev, thought| {
	after = Chat.apply(before, ev.delta)
	reasoned = has_text(after.reasoning)
	if has_text(after.content) {
		starts = !has_text(before.content)
		summary = if (reasoned and starts) status_line(thought_line("thought", thought)) else ""
		summary.concat(added(before.content, after.reasoning, ev.delta.content, |text| text))
	} else if reasoned {
		# The last event of a step has the timings.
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

## A blank line after any text, or else erase the status line.
finish : Chat.Reply -> Str
finish = |reply| if (blank(reply)) Ansi.clear_line else "\n\n"

## A summary line without an answer ends the step, so tool calls follow it directly.
collapsed_finish : Chat.Reply -> Str
collapsed_finish = |reply| if (has_text(reply.reasoning) and !has_text(reply.content)) "\n" else finish(reply)

## e.g. `› reading src/main.roc`, the verb in the accent color.
tool_call : Chat.ToolCall -> Str
tool_call = |call| {
	s = Tools.summary(call)
	verb =
		match s.tool {
			"read_file" => "reading"
			"list_dir" => "listing"
			other => other
		}
	"${View.accent("› ${verb}")} ${s.detail}"
}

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

## ` at 12.5 tok/s`, or nothing if no time passed.
speed : U64, F64 -> Str
speed = |count, ms|
	if ms <= 0 {
		""
	} else {
		tenths = (count.to_f64() * 10000 / ms).round_to_u64_try() ?? 0
		" at ${(tenths // 10).to_str()}.${(tenths % 10).to_str()} tok/s"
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

expect printed([("", " Hi."), ("", " ")]) == "${Ansi.clear_line}Hi.\n\n"

expect printed([(" Let me", ""), (" look.\n", "")]) == "${Ansi.clear_line}${Ansi.dim("Let me")}${Ansi.dim(" look.")}\n\n"

expect printed([("Greet.", ""), ("\n\n", ""), ("", "\n"), ("", "Hi"), ("", " there.")]) == "${Ansi.clear_line}${Ansi.dim("Greet.")}\n\nHi there.\n\n"

# Trailing whitespace is printed once more text follows.
expect printed([("", "a\n"), ("", "\nb")]) == "${Ansi.clear_line}a\n\nb\n\n"

expect printed([("\n", ""), ("", "")]) == Ansi.clear_line

expect printed([]) == Ansi.clear_line

expect ChatView.event(Full, Replied(Chat.empty)) == Ansi.clear_line

expect ChatView.event(Full, Streamed(Chat.empty, { delta: { content: "Hi", reasoning: "", tool_calls: [] }, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}Hi"

# Status line

expect status(Err(NoProgress)) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

expect status(Ok({ total: 1335, cache: 0, processed: 819 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 61%")}"

# The share counts only the uncached tokens.
expect status(Ok({ total: 1100, cache: 1000, processed: 1050 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 50%")}"

expect status(Ok({ total: 1100, cache: 1000, processed: 0 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 0%")}"

expect status(Ok({ total: 1335, cache: 0, processed: 1335 })) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

# A tool call shows no text, so the status line stays.
expect {
	before = { content: "", reasoning: " ", tool_calls: [{ id: "c1", name: "list_dir", arguments: "" }] }
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "{}" }] }
	ChatView.event(Full, Streamed(before, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) }, none)) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"
}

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

expect ChatView.event(Collapsed, Replied(said("Hm", "Hi"))) == "\n\n"

expect ChatView.event(Collapsed, Replied(Chat.empty)) == Ansi.clear_line

# Without reasoning, the answer shows as in full mode.
expect folded(Chat.empty, said("", "Hi"), Err(NoTimings), none) == "${Ansi.clear_line}Hi"

# Tool calls

expect tool_call({ id: "c1", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }) == "${View.accent("› reading")} src/main.roc"

expect ChatView.event(Full, ToolCall({ id: "c1", name: "list_dir", arguments: "{}" })) == "${View.accent("› listing")} .\n"

# Usage

expect
	ChatView.usage(Ok({ generated: 250, generated_ms: 20000.0, prompt: 1030, prompt_ms: 200.0, context: 1280 }), Ok(32768))
		== "${Ansi.dim("input 1030 tokens at 5150.0 tok/s · output 250 tokens at 12.5 tok/s · context 1.3k of 32.8k (3%)")}\n\n"

# A fully cached prompt has no input; the context size may be unknown.
expect
	ChatView.usage(Ok({ generated: 20, generated_ms: 1195.387, prompt: 0, prompt_ms: 0.0, context: 842 }), Err(Unknown))
		== "${Ansi.dim("output 20 tokens at 16.7 tok/s · context 842")}\n\n"

expect ChatView.usage(Err(NoTimings), Ok(32768)) == ""
