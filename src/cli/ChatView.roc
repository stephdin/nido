import ./Ansi
import ./View
import ../agent/Session
import ../agent/Tools
import ../llm/Chat

## What nido prints while the model answers: the status line, the streamed
## text, tool calls and the usage line. Pure.
ChatView :: [].{

	event : Session.AskEvent -> Str
	event = |e|
		match e {
			Thinking => waiting
			Streamed(before, { delta: d, progress, .. }) => streamed(before, d, progress)
			Replied(reply) => finish(reply)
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
		Ansi.clear_line.concat(Ansi.dim(phase(progress)))
	} else {
		delta(before, d)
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
blank = |reply| reply.reasoning.trim().is_empty() and reply.content.trim().is_empty()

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
status = |progress| ChatView.event(Streamed(Chat.empty, { delta: no_text, progress, timings: Err(NoTimings) }))

# Streamed text

expect printed([("", " Hi."), ("", " ")]) == "${Ansi.clear_line}Hi.\n\n"

expect printed([(" Let me", ""), (" look.\n", "")]) == "${Ansi.clear_line}${Ansi.dim("Let me")}${Ansi.dim(" look.")}\n\n"

expect printed([("Greet.", ""), ("\n\n", ""), ("", "\n"), ("", "Hi"), ("", " there.")]) == "${Ansi.clear_line}${Ansi.dim("Greet.")}\n\nHi there.\n\n"

# Trailing whitespace is printed once more text follows.
expect printed([("", "a\n"), ("", "\nb")]) == "${Ansi.clear_line}a\n\nb\n\n"

expect printed([("\n", ""), ("", "")]) == Ansi.clear_line

expect printed([]) == Ansi.clear_line

expect ChatView.event(Replied(Chat.empty)) == Ansi.clear_line

expect ChatView.event(Streamed(Chat.empty, { delta: { content: "Hi", reasoning: "", tool_calls: [] }, progress: Err(NoProgress), timings: Err(NoTimings) })) == "${Ansi.clear_line}Hi"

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
	ChatView.event(Streamed(before, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) })) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"
}

# Tool calls

expect tool_call({ id: "c1", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }) == "${View.accent("› reading")} src/main.roc"

expect ChatView.event(ToolCall({ id: "c1", name: "list_dir", arguments: "{}" })) == "${View.accent("› listing")} .\n"

# Usage

expect
	ChatView.usage(Ok({ generated: 250, generated_ms: 20000.0, prompt: 1030, prompt_ms: 200.0, context: 1280 }), Ok(32768))
		== "${Ansi.dim("input 1030 tokens at 5150.0 tok/s · output 250 tokens at 12.5 tok/s · context 1.3k of 32.8k (3%)")}\n\n"

# A fully cached prompt has no input; the context size may be unknown.
expect
	ChatView.usage(Ok({ generated: 20, generated_ms: 1195.387, prompt: 0, prompt_ms: 0.0, context: 842 }), Err(Unknown))
		== "${Ansi.dim("output 20 tokens at 16.7 tok/s · context 842")}\n\n"

expect ChatView.usage(Err(NoTimings), Ok(32768)) == ""
