import ./Ansi
import ../agent/Session
import ../agent/Tools
import ../llm/Chat
import ../llm/Models

## Everything nido prints, as pure functions returning text.
View :: [].{

	## The lines at start: name, model and folder (dim), then the commands
	## (planned ones dim), then a blank line.
	title : { model : Models.Model, folder : Str } -> Str
	title = |{ model, folder }|
		[
			"${Ansi.bold("nido")}${dot}${model.name}${dot}${Ansi.dim(folder)}",
			Str.join_with(["/models", "/clear", "/exit"].map(accent).concat(planned.map(Ansi.dim)), dot),
			"",
		]
			|> Str.join_with("\n")

	## Commands shown at start but not built yet.
	planned : List(Str)
	planned = ["/help", "/mode"]

	## For a `/command` nido doesn't know, or one that isn't built yet.
	unknown_command : Str -> Str
	unknown_command = |command|
		if planned.contains(command) {
			Ansi.dim("${command} is not available yet.")
		} else {
			Ansi.dim("Unknown command: ${command}. Try /models, /clear or /exit.")
		}

	## Before each line the user types.
	prompt : Str
	prompt = "${accent("›")} "

	## After `/clear`.
	cleared : Str
	cleared = Ansi.dim("Conversation cleared.")

	## The text to print for a session event.
	event : Session.Event -> Str
	event = |e|
		match e {
			Thinking => waiting
			Streamed(before, { delta: d, progress, .. }) => streamed(before, d, progress)
			Replied(reply) => finish(reply)
			ToolCall(call) => "${tool_call(call)}\n"
		}

	## A blank line, then the status line. The first visible text erases only
	## the status line, so the blank line separates each step from the last.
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

	## Reading the prompt, with the share of uncached tokens done, or else
	## generating.
	phase : Try(Chat.Progress, [NoProgress]) -> Str
	phase = |progress|
		match progress {
			Ok({ total, cache, processed }) if processed < total and cache < total => {
				done = if (processed > cache) processed - cache else 0
				"reading prompt · ${(done * 100 // (total - cache)).to_str()}%"
			}
			_ => "thinking…"
		}

	## The text to print for a streamed delta, given the reply before it:
	## reasoning dimmed, then a blank line, then the answer. Both are printed
	## trimmed: leading whitespace is dropped, trailing whitespace is held
	## back until more text follows.
	delta : Chat.Reply, Chat.Delta -> Str
	delta = |before, d| {
		reasoning = added(before.reasoning, before.content, d.reasoning, Ansi.dim)
		content = added(before.content, before.reasoning.concat(d.reasoning), d.content, |text| text)
		reasoning.concat(content)
	}

	## The end of a streamed reply: a newline and a blank line after any text,
	## or else erase the status line (steps that only call tools may show none).
	finish : Chat.Reply -> Str
	finish = |reply|
		if blank(reply) {
			Ansi.clear_line
		} else {
			"\n\n"
		}

	## One line per tool call, e.g. `› reading src/main.roc`: the verb in
	## the accent color so it stands out from the dim reasoning, the path in normal text.
	tool_call : Chat.ToolCall -> Str
	tool_call = |call| {
		s = Tools.summary(call)
		verb =
			match s.tool {
				"read_file" => "reading"
				"list_dir" => "listing"
				other => other
			}
		"${accent("› ${verb}")} ${s.detail}"
	}

	## One dim line after the whole answer, then a blank line.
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

	## One line per model, between blank lines: the alias with the id in
	## parentheses (just the id if there is no alias), then the status. An accent-colored
	## `*` and bold name mark the model in use.
	models : Str, List(Models.Model), Str -> Str
	models = |base_url, list, current_id| {
		if list.is_empty() {
			return "\nThe server at ${base_url} lists no models.\n"
		}
		lines = list.map(
			|m| {
				label = if (m.name == m.id) m.id else "${m.name} ${Ansi.dim("(${m.id})")}"
				if m.id == current_id {
					"${accent("*")} ${Ansi.bold(label)} ${Ansi.dim("· ${m.status}")}"
				} else {
					"  ${label} ${Ansi.dim("· ${m.status}")}"
				}
			},
		)
		"\n${Ansi.bold("Models at ${base_url}")}\n${Str.join_with(lines, "\n")}\n"
	}

	error = |err|
		match err {
			ConfigMissing => "Could not read nido.json. Copy nido.example.json to get started."
			ConfigInvalid(msg) => "nido.json is invalid: ${msg}"
			NoneLoaded => "No model is loaded. Load one on the server, then start nido again."
			TransportErr(msg) => msg
			BadStatus(code, body) => "The server answered ${code.to_str()}: ${body}"
			InvalidJson(msg) => "Could not decode the server's answer: ${msg}"
			Broken(_, Failed(msg)) => msg
			Broken(_, InvalidJson(msg)) => "Could not decode the server's answer: ${msg}"
			Broken(_, BadUtf8) => "The server's answer is not valid UTF-8."
		}
}

## Whether a reply has no visible text yet.
blank : Chat.Reply -> Bool
blank = |reply| reply.reasoning.trim().is_empty() and reply.content.trim().is_empty()

## The one color nido uses to highlight things.
accent : Str -> Str
accent = Ansi.yellow

## A dim separator between items on one line.
dot : Str
dot = Ansi.dim(" · ")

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

expect
	View.title({ model: { id: "a/b", name: "B", status: "loaded", context_size: Err(Unknown) }, folder: "C:\\x" })
		== "${Ansi.bold("nido")}${dot}B${dot}${Ansi.dim("C:\\x")}\n${accent("/models")}${dot}${accent("/clear")}${dot}${accent("/exit")}${dot}${Ansi.dim("/help")}${dot}${Ansi.dim("/mode")}\n"

expect View.unknown_command("/mode") == Ansi.dim("/mode is not available yet.")

expect View.unknown_command("/foo") == Ansi.dim("Unknown command: /foo. Try /models, /clear or /exit.")

## The text printed for a reply that arrives in these pieces.
printed = |pieces| {
	var $reply = Chat.empty
	var $out = ""
	for (reasoning, content) in pieces {
		d = { content, reasoning, tool_calls: [] }
		$out = $out.concat(View.delta($reply, d))
		$reply = Chat.apply($reply, d)
	}
	$out.concat(View.finish($reply))
}

expect printed([("", " Hi."), ("", " ")]) == "${Ansi.clear_line}Hi.\n\n"

expect printed([(" Let me", ""), (" look.\n", "")]) == "${Ansi.clear_line}${Ansi.dim("Let me")}${Ansi.dim(" look.")}\n\n"

expect printed([("Greet.", ""), ("\n\n", ""), ("", "\n"), ("", "Hi"), ("", " there.")]) == "${Ansi.clear_line}${Ansi.dim("Greet.")}\n\nHi there.\n\n"

# Trailing whitespace is printed once more text follows.
expect printed([("", "a\n"), ("", "\nb")]) == "${Ansi.clear_line}a\n\nb\n\n"

expect printed([("\n", ""), ("", "")]) == Ansi.clear_line

expect printed([]) == Ansi.clear_line

expect View.tool_call({ id: "c1", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }) == "${accent("› reading")} src/main.roc"

expect View.tool_call({ id: "c1", name: "list_dir", arguments: "{}" }) == "${accent("› listing")} ."

expect View.event(ToolCall({ id: "c1", name: "list_dir", arguments: "{}" })) == "${accent("› listing")} .\n"

expect View.event(Replied(Chat.empty)) == Ansi.clear_line

no_text = { content: "", reasoning: "", tool_calls: [] }

## The status line after an event with nothing shown yet.
status = |progress| View.event(Streamed(Chat.empty, { delta: no_text, progress, timings: Err(NoTimings) }))

expect status(Err(NoProgress)) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

# While reading the prompt, the share of the uncached tokens done.
expect status(Ok({ total: 1335, cache: 0, processed: 819 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 61%")}"

expect status(Ok({ total: 1100, cache: 1000, processed: 1050 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 50%")}"

expect status(Ok({ total: 1100, cache: 1000, processed: 0 })) == "${Ansi.clear_line}${Ansi.dim("reading prompt · 0%")}"

expect status(Ok({ total: 1335, cache: 0, processed: 1335 })) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"

# A tool call shows no text, so the status line stays.
expect {
	before = { content: "", reasoning: " ", tool_calls: [{ id: "c1", name: "list_dir", arguments: "" }] }
	d = { content: "", reasoning: "", tool_calls: [{ index: 0, id: "", name: "", arguments: "{}" }] }
	View.event(Streamed(before, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) })) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"
}

# Once text shows, events print the text.
expect View.event(Streamed(Chat.empty, { delta: { content: "Hi", reasoning: "", tool_calls: [] }, progress: Err(NoProgress), timings: Err(NoTimings) })) == "${Ansi.clear_line}Hi"

expect
	View.models("u", [{ id: "a/x", name: "A", status: "loaded", context_size: Err(Unknown) }, { id: "b", name: "b", status: "unloaded", context_size: Err(Unknown) }], "b")
		== "\n${Ansi.bold("Models at u")}\n  A ${Ansi.dim("(a/x)")} ${Ansi.dim("· loaded")}\n${accent("*")} ${Ansi.bold("b")} ${Ansi.dim("· unloaded")}\n"

expect View.models("u", [], "b") == "\nThe server at u lists no models.\n"

expect View.error(BadStatus(404.U16, "gone")) == "The server answered 404: gone"

## The new visible part of one kind of text after `piece` is added to `old`.
## `other` is the other kind; if it has text, a blank line separates them.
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

expect
	View.usage(Ok({ generated: 250, generated_ms: 20000.0, prompt: 1030, prompt_ms: 200.0, context: 1280 }), Ok(32768))
		== "${Ansi.dim("input 1030 tokens at 5150.0 tok/s · output 250 tokens at 12.5 tok/s · context 1.3k of 32.8k (3%)")}\n\n"

# A fully cached prompt has nothing to report; the context size may be unknown.
expect
	View.usage(Ok({ generated: 20, generated_ms: 1195.387, prompt: 0, prompt_ms: 0.0, context: 842 }), Err(Unknown))
		== "${Ansi.dim("output 20 tokens at 16.7 tok/s · context 842")}\n\n"

expect View.usage(Err(NoTimings), Ok(32768)) == ""
