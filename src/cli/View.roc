import ./Ansi
import ../agent/Session
import ../agent/Tools
import ../llm/Chat
import ../llm/Models

## Everything nido prints, as pure functions returning text.
View :: [].{

	## The name and a dim status line while nido connects. No newline: the
	## title or `not_connected` replaces it.
	connecting : Str -> Str
	connecting = |url| "${Ansi.bold("nido")}${dot}${Ansi.dim("connecting to ${host(url)}…")}"

	## Just the name, replacing the status line, before an error.
	not_connected : Str
	not_connected = "${Ansi.clear_line}${Ansi.bold("nido")}"

	## Server down: the name (replacing the status line), what to do, and a
	## waiting line that `StillDown` redraws. Back up: a clean screen.
	## Loading: a status line, replaced by whatever comes next.
	wait_event : Session.WaitEvent -> Str
	wait_event = |e|
		match e {
			ServerDown(url) =>
				[
					not_connected,
					"No llama.cpp server at ${url}",
					Ansi.dim("Start llama-server, or change url in nido.conf."),
					waiting_for_server(0),
				]
					|> Str.join_with("\n")
			StillDown(seconds) => "${Ansi.clear_line}${waiting_for_server(seconds)}"
			ServerUp => Ansi.clear_screen
			Loading(name, seconds) => "${Ansi.clear_line}${Ansi.dim("loading ${name}… ${seconds.to_str()}s")}"
		}

	## Numbered in server order, names aligned, `•` before the current model,
	## and how to answer: at start a number, in `/model` Enter keeps the current one.
	picker : List(Models.Model), Try(Models.Model, [None]) -> Str
	picker = |models, current| {
		var $width = 0.U64
		for m in models {
			$width = if (m.name.count_utf8_bytes() > $width) m.name.count_utf8_bytes() else $width
		}
		number_width = models.len().to_str().count_utf8_bytes()
		var $lines = [""]
		var $n = 0.U64
		for m in models {
			$n = $n + 1
			number = $n.to_str()
			marker = if (current.map_ok(|c| c.id) == Ok(m.id)) accent("•") else " "
			padded_number = "${Str.repeat(" ", number_width - number.count_utf8_bytes())}${number}"
			state = if (m.status == "unloaded") "" else "${Str.repeat(" ", $width - m.name.count_utf8_bytes())}  ${Ansi.dim(m.status)}"
			$lines = $lines.append("${marker} ${padded_number}  ${m.name}${state}")
		}
		hint =
			match current {
				Ok(c) => "Pick a model by number, or press Enter to keep ${c.name}."
				Err(None) => "Pick a model by number."
			}
		Str.join_with($lines.append(Ansi.dim(hint)), "\n")
	}

	## The picker's prompt, so it doesn't look like the chat prompt.
	pick_prompt : Str
	pick_prompt = "${Ansi.dim("model")} ${accent("›")} "

	## Leaving `/model`'s picker without a pick: Enter, Ctrl+C or Ctrl+D.
	pick_canceled : Str
	pick_canceled = Ansi.dim("Model selection canceled.")

	not_listed : Str
	not_listed = Ansi.dim("Type one of the numbers above.")

	## After `/model`; the status line from loading is replaced.
	switched : Str -> Str
	switched = |name| "${Ansi.clear_line}${Ansi.dim("Switched to ${name}. The conversation continues.")}"

	already_using : Str -> Str
	already_using = |name| Ansi.dim("Already using ${name}.")

	## Ctrl+C while a model loads from `/model`.
	still_using : Str -> Str
	still_using = |name| "${Ansi.clear_line}${Ansi.dim("Stopped waiting. Still using ${name}.")}"

	## Name and model (replacing the status line), the folder, then a hint.
	title : { model : Models.Model, folder : Str } -> Str
	title = |{ model, folder }|
		[
			"${Ansi.clear_line}${Ansi.bold("nido")}${dot}${model.name}",
			Ansi.dim(folder),
			"",
			Ansi.dim("Type a message, or /help for commands."),
			"",
		]
			|> Str.join_with("\n")

	## The commands and keys, names aligned.
	help : Str
	help = {
		row = |name, text| "  ${accent(name)}${Ansi.dim(text)}"
		[
			"",
			row("/model    ", "pick another model"),
			row("/clear    ", "start a new conversation"),
			row("/help     ", "show this"),
			row("/exit     ", "quit"),
			row("Ctrl+C    ", "stop an answer, or quit at the prompt"),
			"",
		]
			|> Str.join_with("\n")
	}

	unknown_command : Str -> Str
	unknown_command = |command| Ansi.dim("Unknown command: ${command}. Try /help.")

	prompt : Str
	prompt = "${accent("›")} "

	cleared : Str
	cleared = Ansi.dim("Conversation cleared.")

	event : Session.Event -> Str
	event = |e|
		match e {
			Thinking => waiting
			Streamed(before, { delta: d, progress, .. }) => streamed(before, d, progress)
			Replied(reply) => finish(reply)
			ToolCall(call) => "${tool_call(call)}\n"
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
		"${accent("› ${verb}")} ${s.detail}"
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

	error = |err|
		match err {
			ConfigUnreadable(msg) => "Could not read nido.conf: ${msg}"
			ConfigUnwritable(msg) => "Could not create nido.conf: ${msg}"
			BadConfig(BadLine(line)) => "${at_line(line)}: write key = value, or start a comment with #."
			BadConfig(UnknownKey(line, key)) => "${at_line(line)}: unknown setting ${key}."
			BadConfig(DuplicateKey(line, key)) => "${at_line(line)}: ${key} is set twice."
			BadConfig(MissingKey(key)) => "nido.conf: ${key} is missing."
			Unreachable(url) => "No llama.cpp server at ${url}."
			Interrupted => "Interrupted."
			NoModels(url) => "The server at ${url} lists no models."
			LoadFailed(name) => "Could not load ${name}. The llama-server log says why."
			SaveFailed(msg) => "Could not save the model in nido.conf: ${msg}"
			TransportErr(msg) => msg
			BadStatus(code, body) => "The server answered ${status_code(code)}: ${body}"
			InvalidJson(msg) => "Could not decode the server's answer: ${msg}"
			Broken(_, Failed(msg)) => msg
			Broken(_, InvalidJson(msg)) => "Could not decode the server's answer: ${msg}"
			Broken(_, BadUtf8) => "The server's answer is not valid UTF-8."
		}
}

accent : Str -> Str
accent = Ansi.yellow

## `http://127.0.0.1:9931/v1` → `127.0.0.1:9931`.
host : Str -> Str
host = |url| {
	rest = url.drop_prefix("http://").drop_prefix("https://")
	Str.split_on(rest, "/").first() ?? rest
}

waiting_for_server : U64 -> Str
waiting_for_server = |seconds| Ansi.dim("waiting for the server… ${seconds.to_str()}s (Ctrl+C to quit)")

status_code : U16 -> Str
status_code = |code| code.to_str()

at_line : U64 -> Str
at_line = |line| "nido.conf, line ${line.to_str()}"

dot : Str
dot = Ansi.dim(" · ")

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

## The text printed for a reply that arrives in these (reasoning, content) pieces.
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

no_text = { content: "", reasoning: "", tool_calls: [] }

## The status line after an event with nothing shown yet.
status = |progress| View.event(Streamed(Chat.empty, { delta: no_text, progress, timings: Err(NoTimings) }))

# Start and commands

expect
	View.title({ model: { id: "a/b", name: "B", status: "loaded", context_size: Err(Unknown) }, folder: "C:\\x" })
		== "${Ansi.clear_line}${Ansi.bold("nido")}${dot}B\n${Ansi.dim("C:\\x")}\n\n${Ansi.dim("Type a message, or /help for commands.")}\n"

expect View.connecting("http://127.0.0.1:9931/v1") == "${Ansi.bold("nido")}${dot}${Ansi.dim("connecting to 127.0.0.1:9931…")}"

expect
	View.wait_event(ServerDown("http://x/v1"))
		== "${View.not_connected}\nNo llama.cpp server at http://x/v1\n${Ansi.dim("Start llama-server, or change url in nido.conf.")}\n${Ansi.dim("waiting for the server… 0s (Ctrl+C to quit)")}"

expect View.wait_event(StillDown(14)) == "${Ansi.clear_line}${Ansi.dim("waiting for the server… 14s (Ctrl+C to quit)")}"

expect host("https://example.org") == "example.org"

expect host("127.0.0.1:9931/v1") == "127.0.0.1:9931"

expect View.help.contains("${accent("/clear    ")}${Ansi.dim("start a new conversation")}")

expect View.unknown_command("/foo") == Ansi.dim("Unknown command: /foo. Try /help.")

# Streamed text

expect printed([("", " Hi."), ("", " ")]) == "${Ansi.clear_line}Hi.\n\n"

expect printed([(" Let me", ""), (" look.\n", "")]) == "${Ansi.clear_line}${Ansi.dim("Let me")}${Ansi.dim(" look.")}\n\n"

expect printed([("Greet.", ""), ("\n\n", ""), ("", "\n"), ("", "Hi"), ("", " there.")]) == "${Ansi.clear_line}${Ansi.dim("Greet.")}\n\nHi there.\n\n"

# Trailing whitespace is printed once more text follows.
expect printed([("", "a\n"), ("", "\nb")]) == "${Ansi.clear_line}a\n\nb\n\n"

expect printed([("\n", ""), ("", "")]) == Ansi.clear_line

expect printed([]) == Ansi.clear_line

expect View.event(Replied(Chat.empty)) == Ansi.clear_line

expect View.event(Streamed(Chat.empty, { delta: { content: "Hi", reasoning: "", tool_calls: [] }, progress: Err(NoProgress), timings: Err(NoTimings) })) == "${Ansi.clear_line}Hi"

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
	View.event(Streamed(before, { delta: d, progress: Err(NoProgress), timings: Err(NoTimings) })) == "${Ansi.clear_line}${Ansi.dim("thinking…")}"
}

# Tool calls

expect View.tool_call({ id: "c1", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }) == "${accent("› reading")} src/main.roc"

expect View.event(ToolCall({ id: "c1", name: "list_dir", arguments: "{}" })) == "${accent("› listing")} .\n"

# Usage

expect
	View.usage(Ok({ generated: 250, generated_ms: 20000.0, prompt: 1030, prompt_ms: 200.0, context: 1280 }), Ok(32768))
		== "${Ansi.dim("input 1030 tokens at 5150.0 tok/s · output 250 tokens at 12.5 tok/s · context 1.3k of 32.8k (3%)")}\n\n"

# A fully cached prompt has no input; the context size may be unknown.
expect
	View.usage(Ok({ generated: 20, generated_ms: 1195.387, prompt: 0, prompt_ms: 0.0, context: 842 }), Err(Unknown))
		== "${Ansi.dim("output 20 tokens at 16.7 tok/s · context 842")}\n\n"

expect View.usage(Err(NoTimings), Ok(32768)) == ""

# Models and errors

model = |name, state| { id: "id-${name}", name, status: state, context_size: Err(Unknown) }

expect
	View.picker([model("lfm", "loaded"), model("qwen3-8b", "loaded"), model("mini", "unloaded")], Ok(model("qwen3-8b", "loaded")))
		== Str.join_with(
			[
				"",
				"  1  lfm       ${Ansi.dim("loaded")}",
				"${accent("•")} 2  qwen3-8b  ${Ansi.dim("loaded")}",
				"  3  mini",
				Ansi.dim("Pick a model by number, or press Enter to keep qwen3-8b."),
			],
			"\n",
		)

expect View.picker([model("a", "loading")], Err(None)) == "\n  1  a  ${Ansi.dim("loading")}\n${Ansi.dim("Pick a model by number.")}"

expect View.wait_event(Loading("q", 12)) == "${Ansi.clear_line}${Ansi.dim("loading q… 12s")}"

expect View.error(BadStatus(404.U16, "gone")) == "The server answered 404: gone"
