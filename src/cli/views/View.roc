import ./Ansi
import ./Style
import ../Input
import ../../agent/Prompt
import ../../agent/Server
import ../../agent/Session
import ../../agent/Text
import ../../llm/Chat
import ../../llm/Provider

## What nido prints around the chat: start-up, `/help` and what the commands say.
## Pure.
View :: [].{

	## The name and a dim status line, no newline: the title or `nido` replaces it.
	connecting : Str -> Str
	connecting = |url| Style.heading(Ansi.dim("connecting to ${Provider.host(url)}…"))

	## The waiting lines for `Server.WaitEvent`s; each replaces the status line.
	wait_event : Server.WaitEvent -> Str
	wait_event = |e|
		match e {
			ServerDown(url, provider) =>
				[
					Style.nido,
					no_server_event(provider, url),
					Ansi.dim(Provider.unreachable_hint(provider)),
					waiting_for_server(0),
				]
					|> Str.join_with("\n")
			StillDown(seconds) => "${Ansi.clear_line}${waiting_for_server(seconds)}"
			ServerUp => Ansi.clear_screen
			Loading(name, seconds) =>
				Ansi.clear_line
					.concat(Style.going("loading ${name}…"))
					.concat(Ansi.dim(" ${seconds.to_str()}s"))
		}

	## The terminal window title, as an OSC sequence: `nido · <provider> · <model> — <folder>`.
	window_title : {
		provider : Str,
		model : Str,
		folder : Str,
	} -> Str
	window_title = |{ provider, model, folder }|
		Ansi.title("nido · ${provider} · ${model} — ${folder}")

	## The window title and the title for what is active now.
	active_window_title : Session.Active -> Str
	active_window_title = |active| window_title(title_parts(active))

	active_title : Session.Active -> Str
	active_title = |active| title(title_parts(active))

	## Provider and model (replacing the status line), the folder, then a hint.
	title : {
		provider : Str,
		model : Str,
		folder : Str,
	} -> Str
	title = |{ provider, model, folder }| {
		label = "${provider} · ${model}"
		window = window_title({ provider, model, folder })
		[
			"${window}${Ansi.clear_line}${Style.heading(label)}",
			Ansi.dim(folder),
			"",
			Ansi.dim("Type a message, or /help for commands."),
		]
			|> Str.join_with("\n")
	}

	## The dim warning after the title when `AGENTS.md` was cut; empty when it fits
	## or is missing.
	instructions_cut : Try(Prompt.Instructions, [Missing]) -> Str
	instructions_cut = |instructions|
		match instructions {
			Ok(fitted) if fitted.shown_chars < fitted.total_chars =>
				Ansi.dim(cut_warning(fitted.total_chars, fitted.shown_chars))
			_ => ""
		}

	## The `/context` block: the system prompt, the tools offered and the message
	## counts. An empty tools section keeps its count and drops the list.
	context : {
		prompt : Str,
		tools : List(Str),
		messages : List(Chat.Message),
	} -> Str
	context = |input| {
		system_section =
			if input.prompt.is_empty() {
				"system prompt"
			} else {
				"system prompt\n${input.prompt}"
			}
		tools_section =
			if input.tools.is_empty() {
				"tools (0)"
			} else {
				"tools (${input.tools.len().to_str()})\n${Str.join_with(input.tools, ", ")}"
			}
		messages_section =
			"messages (${input.messages.len().to_str()})\n${role_counts(input.messages)}"
		[
			"context",
			system_section,
			tools_section,
			messages_section,
		]
			|> Str.join_with("\n\n")
	}

	## The block after a session loads.
	resumed : U64, Str, U64 -> Str
	resumed = |id, name, messages|
		"Resumed #${id.to_str()} · ${name} · ${Text.counted(messages, "message", "messages")}."

	## The dim line under the resumed block: where the loaded conversation talks.
	resumed_endpoint : Provider.Destination, Str -> Str
	resumed_endpoint = |dest, name|
		Ansi.dim("Conversation resumed · ${dest.label} · ${name} · ${dest.host}")

	## A resumed session whose saved provider no preset names any more.
	saved_provider : Str -> Str
	saved_provider = |word|
		"This session was saved on ${word}, which is not a known provider. Use /provider to switch."

	## A resumed session whose provider no longer lists its model.
	model_gone : Str -> Str
	model_gone = |name|
		"The server no longer lists ${name}. Use /model to pick another."

	## A message typed while the conversation's provider and model are not the
	## active ones: nothing is sent until the user switches explicitly.
	not_here : Str, Str -> Str
	not_here = |label, name|
		"This conversation is on ${label} · ${name}. Use /provider or /model to switch."

	## `/new` when the configured default cannot be reached: the active endpoint stays.
	configured_unreachable : Str
	configured_unreachable =
		Ansi.dim("Could not reach the configured provider. Still using the current one.")

	## Enter, Ctrl+C or Ctrl+D at the sessions picker.
	session_unchanged : Str
	session_unchanged = Ansi.dim("Session unchanged.")

	## `/resume <id>` when that session is not saved.
	session_missing : U64 -> Str
	session_missing = |id| Ansi.dim("No saved session #${id.to_str()}.")

	## Start-up warning when `sessions.db` cannot be used.
	sessions_off : Str -> Str
	sessions_off = |reason| Ansi.dim("Sessions are off: ${reason}")

	sessions_save_failed : Str -> Str
	sessions_save_failed = |reason| Ansi.dim("Sessions could not be saved: ${reason}")

	sessions_read_failed : Str -> Str
	sessions_read_failed = |reason| Ansi.dim("Sessions could not be read: ${reason}")

	## The heading of `/provider`.
	provider_title : Str
	provider_title =
		[
			Style.heading(Ansi.dim("provider")),
			Ansi.dim("Where the conversation is sent. ${keys_hint}"),
		]
			|> Str.join_with("\n")

	provider_unchanged : Str
	provider_unchanged = Ansi.dim("Provider unchanged.")

	## The heading of `/setup` and the setup on first start.
	setup_title : Str
	setup_title =
		[
			Style.heading(Ansi.dim("setup")),
			Ansi.dim(keys_hint),
		]
			|> Str.join_with("\n")

	## The server URL question for llama.cpp; Enter keeps `current`.
	url_question : Provider.Profile, Str -> Str
	url_question = |provider, current| {
		label = "\n${provider.label} server URL"
		"${label} ${Ansi.dim("(Enter keeps ${current})")}"
	}

	## The question for an API key that is not in the env yet: it is visible while
	## typing, its line erased after Enter, and saved in `.env`.
	key_question : Provider.Profile, Str -> Str
	key_question = |provider, name| {
		label = "\n${provider.label} API key"
		"${label} ${Ansi.dim("(stored in .env as ${name})")}"
	}

	## A status line, no newline: `connected` or a wait event replaces it.
	checking : Str -> Str
	checking = |url| Ansi.dim("checking ${Provider.host(url)}…")

	connected : Str, U64 -> Str
	connected = |url, count| {
		Style.status_line("Connected to ${url} · ${Text.counted(count, "model", "models")}.")
	}

	## Like `wait_event`, but Ctrl+C goes back to the URL question.
	setup_wait_event : Server.WaitEvent -> Str
	setup_wait_event = |e|
		match e {
			ServerDown(url, provider) => {
				down = no_server_event(provider, url)
				"${Ansi.clear_line}${down}\n${waiting_in_setup(0)}"
			}
			StillDown(seconds) => "${Ansi.clear_line}${waiting_in_setup(seconds)}"
			ServerUp | Loading(_, _) => Ansi.clear_line
		}

	## The heading of `/tools`.
	tools_title : Str
	tools_title =
		[
			Style.heading(Ansi.dim("tools")),
			Ansi.dim("What the model may do with each tool. ${keys_hint}"),
		]
			|> Str.join_with("\n")

	tools_unchanged : Str
	tools_unchanged = Ansi.dim("Tools unchanged.")

	tools_saved : Str
	tools_saved = Ansi.dim("Tools saved in nido.conf; they apply from the next message.")

	settings_unchanged : Str
	settings_unchanged = Ansi.dim("Settings unchanged.")

	settings_saved : Str
	settings_saved = Ansi.dim("Settings saved in nido.conf.")

	model_unchanged : Str
	model_unchanged = Ansi.dim("Model unchanged.")

	## Replaces the loading line after a provider or server change.
	switched : Str -> Str
	switched = |name| Style.status_line("Switched to ${name}. The conversation continues.")

	## After `/setup` and `/provider` moved the conversation to another provider.
	provider_switched : Provider.Destination, Str -> Str
	provider_switched = |dest, name| {
		lead = "Switched to ${dest.label} · ${name}."
		Style.status_line("${lead} The conversation will now be sent to ${dest.host}.")
	}

	## After `/setup` moved to a new server that has the current model too.
	moved : Str, Str -> Str
	moved = |name, url|
		Style.status_line("Using ${name} at ${Provider.host(url)}. The conversation continues.")

	already_using : Str -> Str
	already_using = |name| Ansi.dim("Already using ${name}.")

	## Ctrl+C while a model loads; replaces the loading line.
	still_using : Str -> Str
	still_using = |name| Style.status_line("Stopped waiting. Still using ${name}.")

	## The commands and keys, names aligned.
	help : Str
	help = {
		row = |word, does| "  ${Style.accent(Style.pad_right(word, 10))}${Ansi.dim(does)}"
		Input.commands
			.map(|{ word, does, .. }| row(word, does))
			.append(row("Ctrl+C/D", "stop an answer, or quit at the prompt"))
			|> Str.join_with("\n")
	}

	unknown_command : Str -> Str
	unknown_command = |command| Ansi.dim("Unknown command: ${command}. Try /help.")

	## A block of its own, so there is always one blank line above it.
	prompt : Str
	prompt = "\n${Style.accent("›")} "
}

title_parts = |{ ports, model }| {
	provider = ports.endpoint.provider.label
	{ provider, model: model.name, folder: ports.project.folder }
}

no_server_event : Provider.Profile, Str -> Str
no_server_event = |provider, url|
	if provider.waits {
		"No llama.cpp server at ${url}"
	} else {
		"No server at ${url}."
	}

keys_hint : Str
keys_hint = "Enter keeps the current value, Ctrl+C cancels."

waiting_in_setup : U64 -> Str
waiting_in_setup = |seconds| waiting(seconds, "Ctrl+C to change the URL")

waiting_for_server : U64 -> Str
waiting_for_server = |seconds| waiting(seconds, "Ctrl+C to change settings")

## `◌ waiting for the server… 12s (Ctrl+C to change settings)`.
waiting : U64, Str -> Str
waiting = |seconds, keys|
	"${Style.going("waiting for the server…")}${Ansi.dim(" ${seconds.to_str()}s (${keys})")}"

## The warning when `AGENTS.md` was cut: total characters, then the part shown.
cut_warning : U64, U64 -> Str
cut_warning = |total, shown| {
	got = "the model got the first ${shown.to_str()}."
	"AGENTS.md is ${total.to_str()} characters; ${got} Shorten it to send the rest."
}

## `1 system · 4 user · 5 assistant · 2 tool`, zeros included.
role_counts : List(Chat.Message) -> Str
role_counts = |messages| {
	var $system_count = 0.U64
	var $user_count = 0.U64
	var $assistant_count = 0.U64
	var $tool_count = 0.U64
	for message in messages {
		match message {
			System(_) => {
				$system_count = $system_count + 1
			}
			User(_) => {
				$user_count = $user_count + 1
			}
			Assistant(_) => {
				$assistant_count = $assistant_count + 1
			}
			Tool(_) => {
				$tool_count = $tool_count + 1
			}
		}
	}
	system_count = $system_count
	user_count = $user_count
	assistant_count = $assistant_count
	tool_count = $tool_count
	[
		"${system_count.to_str()} system",
		"${user_count.to_str()} user",
		"${assistant_count.to_str()} assistant",
		"${tool_count.to_str()} tool",
	]
		|> Str.join_with(" · ")
}

# Tests

# Start-up

expect View.connecting("http://127.0.0.1:9931/v1") == "${Ansi.bold("nido")}${Style.dot}${Ansi.dim("connecting to 127.0.0.1:9931…")}"

expect
	View.wait_event(ServerDown("http://x/v1", Provider.llama_cpp))
		== "${Style.nido}\nNo llama.cpp server at http://x/v1\n${Ansi.dim("Start llama-server, or change url in nido.conf.")}\n${Style.going("waiting for the server…")}${Ansi.dim(" 0s (Ctrl+C to change settings)")}"

expect
	View.wait_event(ServerDown("https://x/v1", Provider.opencode_zen))
		== "${Style.nido}\nNo server at https://x/v1.\n${Ansi.dim("Check url and api_key in nido.conf and .env.")}\n${Style.going("waiting for the server…")}${Ansi.dim(" 0s (Ctrl+C to change settings)")}"

expect View.wait_event(StillDown(14)) == "${Ansi.clear_line}${Style.going("waiting for the server…")}${Ansi.dim(" 14s (Ctrl+C to change settings)")}"

expect View.wait_event(Loading("q", 12)) == "${Ansi.clear_line}${Style.going("loading q…")}${Ansi.dim(" 12s")}"

expect View.window_title({ provider: "OpenCode Zen", model: "B", folder: "C:\\x" }) == Ansi.title("nido · OpenCode Zen · B — C:\\x")

expect
	View.title({ provider: "llama.cpp", model: "B", folder: "C:\\x" })
		== "${Ansi.title("nido · llama.cpp · B — C:\\x")}${Ansi.clear_line}${Ansi.bold("nido")}${Style.dot}llama.cpp · B\n${Ansi.dim("C:\\x")}\n\n${Ansi.dim("Type a message, or /help for commands.")}"

# Project instructions

expect
	View.instructions_cut(Ok({ text: "x", shown_chars: 31800, total_chars: 52000 }))
		== Ansi.dim("AGENTS.md is 52000 characters; the model got the first 31800. Shorten it to send the rest.")

expect View.instructions_cut(Ok({ text: "x", shown_chars: 10, total_chars: 10 })) == ""

expect View.instructions_cut(Err(Missing)) == ""

# /context

expect
	View.context({
		prompt: "You are nido.",
		tools: ["read_file", "run_command"],
		messages: [
			System("You are nido."),
			User("hi"),
			Assistant({ content: "hello", tool_calls: [] }),
			Tool({ call_id: "c1", content: "ok" }),
		],
	})
		== "context\n\nsystem prompt\nYou are nido.\n\ntools (2)\nread_file, run_command\n\nmessages (4)\n1 system · 1 user · 1 assistant · 1 tool"

expect
	View.context({ prompt: "You are nido.", tools: [], messages: [] })
		== "context\n\nsystem prompt\nYou are nido.\n\ntools (0)\n\nmessages (0)\n0 system · 0 user · 0 assistant · 0 tool"

expect
	View.context({ prompt: "P", tools: ["read_file"], messages: [System("P"), User("u")] })
		.contains("\nmessages (2)\n1 system · 1 user · 0 assistant · 0 tool")

# Sessions

expect View.resumed(12, "Fix the parser bug", 14) == "Resumed #12 · Fix the parser bug · 14 messages."

expect View.resumed(9, "Other", 1) == "Resumed #9 · Other · 1 message."

expect View.session_missing(12) == Ansi.dim("No saved session #12.")

expect View.sessions_off("locked") == Ansi.dim("Sessions are off: locked")

# Setup

expect View.connected("http://h/v1", 1) == "${Ansi.clear_line}${Ansi.dim("Connected to http://h/v1 · 1 model.")}"

expect View.provider_switched({ label: "OpenCode Zen", host: "opencode.ai" }, "qwen3") == "${Ansi.clear_line}${Ansi.dim("Switched to OpenCode Zen · qwen3. The conversation will now be sent to opencode.ai.")}"

expect View.url_question(Provider.llama_cpp, "http://127.0.0.1:9931/v1") == "\nllama.cpp server URL ${Ansi.dim("(Enter keeps http://127.0.0.1:9931/v1)")}"

expect View.key_question(Provider.opencode_zen, "OPENCODE_API_KEY") == "\nOpenCode Zen API key ${Ansi.dim("(stored in .env as OPENCODE_API_KEY)")}"

# Commands and errors

expect View.help.contains("${Style.accent("/new      ")}${Ansi.dim("start a new conversation")}")

expect View.help.contains("${Style.accent("/context  ")}${Ansi.dim("show what the model is given")}")

expect View.help.contains("${Style.accent("/model    ")}${Ansi.dim("pick a model")}")

expect View.help.contains("${Style.accent("/resume   ")}${Ansi.dim("resume a saved session (or /resume <id>)")}")

expect View.help.contains("${Style.accent("/help     ")}${Ansi.dim("list commands and keys")}")

expect View.help.contains("${Style.accent("Ctrl+C/D  ")}${Ansi.dim("stop an answer, or quit at the prompt")}")

expect View.prompt == "\n${Style.accent("›")} "

expect View.unknown_command("/foo") == Ansi.dim("Unknown command: /foo. Try /help.")
