import ./Ansi
import ../agent/Prompt
import ../agent/Server
import ../agent/Session
import ../agent/Text
import ../agent/Tool
import ../agent/Transcript
import ../llm/Chat
import ../llm/Models
import ../llm/Provider

## What nido prints around the chat: start-up, the model picker, commands and
## errors. Pure; the chat itself is in `ChatView`.
View :: [].{

	## The highlight color, shared by every view.
	accent : Str -> Str
	accent = Ansi.yellow

	## The dim rail before a line of tool output.
	rail : Str
	rail = "${Ansi.dim("│")} "

	## `◌` and a lead in the accent color: a status that is still going on.
	going : Str -> Str
	going = |lead| accent("◌ ${lead}")

	## A status line replacing the current line: `◌` and `lead` in the accent
	## color, then pre-styled `rest`.
	busy_line : Str, Str -> Str
	busy_line = |lead, rest| Ansi.clear_line.concat(going(lead)).concat(rest)

	## A message on its own: a blank line before, the end of the line after.
	## Everything nido prints is spaced this way, the prompt too.
	block : Str -> Str
	block = |text| "\n${text}\n"

	## Replaces the line the cursor is on with dim text: a status like `waiting…`,
	## or the sentence that ends one.
	status_line : Str -> Str
	status_line = |text| Ansi.clear_line.concat(Ansi.dim(text))

	## The name on its own, replacing the status line: before the picker, or
	## above the message when no server answers.
	nido : Str
	nido = "${Ansi.clear_line}${Ansi.bold("nido")}"

	## The name and a dim status line, no newline: the title or `nido` replaces it.
	connecting : Str -> Str
	connecting = |url| heading(Ansi.dim("connecting to ${Provider.host(url)}…"))

	## The waiting lines for `Server.WaitEvent`s; each replaces the status line.
	wait_event : Server.WaitEvent -> Str
	wait_event = |e|
		match e {
			ServerDown(url, provider) =>
				[
					nido,
					no_server_event(provider, url),
					Ansi.dim(Provider.unreachable_hint(provider)),
					waiting_for_server(0),
				]
					|> Str.join_with("\n")
			StillDown(seconds) => "${Ansi.clear_line}${waiting_for_server(seconds)}"
			ServerUp => Ansi.clear_screen
			Loading(name, seconds) =>
				Ansi.clear_line
					.concat(going("loading ${name}…"))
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
		top = "${window_title({ provider, model, folder })}${Ansi.clear_line}${heading(label)}"
		[
			top,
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

	## Numbered in server order, `▸` and bold on the current model. With a
	## current model, Enter keeps it.
	picker : List(Models.Model), Try(Models.Model, [None]) -> Str
	picker = |models, current| {
		name_width = widest(models.map(|m| m.name))
		number_width = models.len().to_str().count_utf8_bytes()
		var $lines = [""]
		var $n = 0.U64
		for model in models {
			$n = $n + 1
			selected = current.map_ok(|c| c.id) == Ok(model.id)
			marker = if (selected) accent("▸") else " "
			number = pad_left($n.to_str(), number_width)
			number_shown = if (selected) Ansi.bold(number) else number
			name =
				match status_word(model.status) {
					Ok(word) => {
						label = pad_right(model.name, name_width)
						"${if (selected) Ansi.bold(label) else label}  ${Ansi.dim(word)}"
					}
					Err(Unloaded) => if (selected) Ansi.bold(model.name) else model.name
				}
			$lines = $lines.append("${marker} ${number_shown}  ${name}")
		}
		hint =
			match current {
				Ok(c) => "Pick a model by number, or press Enter to keep ${c.name}."
				Err(None) => "Pick a model by number."
			}
		Str.join_with($lines.append(Ansi.dim(hint)), "\n")
	}

	## The saved sessions, newest first; the current one is marked and bold.
	## Empty returns one dim sentence without a heading.
	sessions : List(Transcript.Summary), Try(U64, [Unsaved]), U64 -> Str
	sessions = |summaries, current, now_ms| {
		if summaries.is_empty() {
			return Ansi.dim("No saved sessions yet.")
		}
		id_width = widest(summaries.map(|summary| summary.id.to_str()))
		var $lines = ["sessions"]
		for summary in summaries {
			selected =
				match current {
					Ok(id) => id == summary.id
					Err(Unsaved) => False
				}
			marker = if (selected) accent("▸") else " "
			id_text = pad_left(summary.id.to_str(), id_width)
			id_shown = if (selected) Ansi.bold(id_text) else id_text
			title_shown = if (selected) Ansi.bold(summary.title) else summary.title
			detail = Str.join_with(
				[
					Text.counted(summary.messages, "message", "messages"),
					Transcript.relative(summary.updated_ms, now_ms),
					summary.model,
				],
				" · ",
			)
			shown = "${marker} ${id_shown}  ${title_shown}"
			dim = Ansi.dim("· ${detail}")
			$lines = $lines.append("${shown} ${dim}")
		}
		Str.join_with($lines, "\n")
	}

	## The prompt for `/resume`'s picker.
	sessions_prompt : Str
	sessions_prompt = "${Ansi.dim("sessions")} ${accent("›")} "

	sessions_hint : Str
	sessions_hint = Ansi.dim("Pick a session by id, or press Enter to keep the current session.")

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
			heading(Ansi.dim("provider")),
			Ansi.dim("Where the conversation is sent. ${keys_hint}"),
		]
			|> Str.join_with("\n")

	provider_unchanged : Str
	provider_unchanged = Ansi.dim("Provider unchanged.")

	## The heading of `/setup` and the setup on first start.
	setup_title : Str
	setup_title =
		[
			heading(Ansi.dim("setup")),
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

	## The prompt for every setup question.
	setup_prompt : Str
	setup_prompt = "${Ansi.dim("setup")} ${accent("›")} "

	## A status line, no newline: `connected` or a wait event replaces it.
	checking : Str -> Str
	checking = |url| Ansi.dim("checking ${Provider.host(url)}…")

	connected : Str, U64 -> Str
	connected = |url, count| {
		status_line("Connected to ${url} · ${Text.counted(count, "model", "models")}.")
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

	## A question with a list to pick from: label, note and value of each option.
	Question(a) : { question : Str, items : List((Str, Str, a)) }

	## The provider choice of setup and `/provider`, one row per preset.
	provider_options : Question(Provider.Profile)
	provider_options = {
		question: "provider",
		items: Provider.all.map(|profile| (profile.label, "", profile)),
	}

	statistics_options : Question(Bool)
	statistics_options = {
		question: "statistics",
		items: [
			("yes", "a line after each answer", True),
			("no", "", False),
		],
	}

	thinking_options : Question([Full, Collapsed])
	thinking_options = {
		question: "thinking",
		items: [
			("full", "reasoning streams dimmed", Full),
			("collapsed", "one line shows progress", Collapsed),
		],
	}

	## A setup question as a numbered list: label, dim note, `▸` and bold on the
	## current label.
	options : Str, List((Str, Str)), Str -> Str
	options = |question, items, current| {
		label_width = widest(items.map(|(label, _)| label))
		var $lines = ["", question]
		var $n = 0.U64
		for (label, note) in items {
			$n = $n + 1
			selected = label == current
			marker = if (selected) accent("▸") else " "
			number = $n.to_str()
			number_shown = if (selected) Ansi.bold(number) else number
			text =
				if note.is_empty() {
					if (selected) Ansi.bold(label) else label
				} else {
					shown = pad_right(label, label_width)
					"${if (selected) Ansi.bold(shown) else shown}  ${Ansi.dim(note)}"
				}
			$lines = $lines.append("${marker} ${number_shown}  ${text}")
		}
		Str.join_with($lines, "\n")
	}

	## The heading of `/tools`.
	tools_title : Str
	tools_title =
		[
			heading(Ansi.dim("tools")),
			Ansi.dim("What the model may do with each tool. ${keys_hint}"),
		]
			|> Str.join_with("\n")

	## The question for one tool: allow, ask or deny, with what each means.
	permission_options : Tool.Spec -> Question(Tool.Permission)
	permission_options = |tool| {
		allow_note =
			if tool.name == "run_command" {
				"any command runs without asking"
			} else {
				"runs without asking"
			}
		{
			question: "${tool.name}  ${Ansi.dim(tool.purpose)}",
			items: [
				(Tool.permission_word(Allow), allow_note, Allow),
				(Tool.permission_word(Ask), "asks you first", Ask),
				(Tool.permission_word(Deny), "turned off", Deny),
			],
		}
	}

	## The prompt for the questions of `/tools`.
	tools_prompt : Str
	tools_prompt = "${Ansi.dim("tools")} ${accent("›")} "

	tools_unchanged : Str
	tools_unchanged = Ansi.dim("Tools unchanged.")

	tools_saved : Str
	tools_saved = Ansi.dim("Tools saved in nido.conf; they apply from the next message.")

	settings_unchanged : Str
	settings_unchanged = Ansi.dim("Settings unchanged.")

	settings_saved : Str
	settings_saved = Ansi.dim("Settings saved in nido.conf.")

	## Unlike the chat prompt, so it's clear the line goes to the picker.
	pick_prompt : Str
	pick_prompt = "${Ansi.dim("model")} ${accent("›")} "

	model_unchanged : Str
	model_unchanged = Ansi.dim("Model unchanged.")

	not_listed : Str
	not_listed = Ansi.dim("Type one of the numbers above.")

	## Replaces the loading line after a provider or server change.
	switched : Str -> Str
	switched = |name| status_line("Switched to ${name}. The conversation continues.")

	## After `/setup` and `/provider` moved the conversation to another provider.
	provider_switched : Provider.Destination, Str -> Str
	provider_switched = |dest, name| {
		lead = "Switched to ${dest.label} · ${name}."
		status_line("${lead} The conversation will now be sent to ${dest.host}.")
	}

	## After `/setup` moved to a new server that has the current model too.
	moved : Str, Str -> Str
	moved = |name, url|
		status_line("Using ${name} at ${Provider.host(url)}. The conversation continues.")

	already_using : Str -> Str
	already_using = |name| Ansi.dim("Already using ${name}.")

	## Ctrl+C while a model loads; replaces the loading line.
	still_using : Str -> Str
	still_using = |name| status_line("Stopped waiting. Still using ${name}.")

	## The commands and keys, names aligned.
	help : Str
	help = {
		row = |name, text| "  ${accent(pad_right(name, 10))}${Ansi.dim(text)}"
		[
			row("/new", "start a new conversation"),
			row("/model", "pick a model"),
			row("/provider", "switch the provider and model"),
			row("/setup", "change the settings"),
			row("/tools", "choose what the model may do"),
			row("/context", "show what the model is given"),
			row("/resume", "resume a saved session (or /resume <id>)"),
			row("/help", "list commands and keys"),
			row("/exit", "quit"),
			row("Ctrl+C/D", "stop an answer, or quit at the prompt"),
		]
			|> Str.join_with("\n")
	}

	unknown_command : Str -> Str
	unknown_command = |command| Ansi.dim("Unknown command: ${command}. Try /help.")

	## A block of its own, so there is always one blank line above it.
	prompt : Str
	prompt = "\n${accent("›")} "

	extra_unreachable = |provider, url| {
		if provider.waits {
			"No llama.cpp server at ${url}."
		} else {
			"No server at ${url}.\n${Provider.unreachable_hint(provider)}"
		}
	}
	error = |err|
		match err {
			ConfigUnreadable(msg) => "Could not read nido.conf: ${msg}"
			BadConfig(BadLine(line)) =>
				"${at_line(line)}: write key = value, or start a comment with #."
			BadConfig(UnknownKey(line, key)) => "${at_line(line)}: unknown setting ${key}."
			BadConfig(DuplicateKey(line, key)) => "${at_line(line)}: ${key} is set twice."
			BadConfig(MissingKey(key)) => "nido.conf: ${key} is missing."
			BadConfig(BadValue(line, key, words)) => "${at_line(line)}: ${key} is ${either(words)}."
			BadConfig(EmptyValue(line, key)) => "${at_line(line)}: ${key} cannot be empty."
			EnvUnreadable(msg) => "Could not read .env: ${msg}"
			BadEnv(BadLine(line)) =>
				"${env_at_line(line)}: write KEY=value, or start a comment with #."
			MissingKey(name) => "${name} is not set. Add it to .env or the environment."
			Unreachable(url) => "No server at ${url}."
			Interrupted => "Interrupted."
			NoModels(url) => "The server at ${url} lists no models."
			LoadFailed(name) => "Could not load ${name}. The llama-server log says why."
			SaveFailed(msg) => "Could not save nido.conf: ${msg}"
			EnvSaveFailed(msg) => "Could not save .env: ${msg}"
			TransportErr(msg) => msg
			BadStatus(code, body) => "The server answered ${status_code(code)}: ${body}"
			InvalidJson(msg) => "Could not decode the server's answer: ${msg}"
			Broken(_, Failed(msg)) => msg
			Broken(_, InvalidJson(msg)) => "Could not decode the server's answer: ${msg}"
			Broken(_, BadUtf8) => "The server's answer is not valid UTF-8."
			Broken(_, ServerErr(msg)) => "The server reported an error: ${msg}"
		}

	## Like `error`, but an unreachable URL names the provider's hint.
	error_for = |provider, err|
		match err {
			Unreachable(url) => extra_unreachable(provider, url)
			_ => error(err)
		}
}

title_parts = |{ ports, model }| {
	provider = ports.endpoint.provider.label
	{ provider, model: model.name, folder: ports.project.folder }
}

dot : Str
dot = Ansi.dim(" · ")

## `nido · text`: the name and what is going on.
heading : Str -> Str
heading = |text| "${Ansi.bold("nido")}${dot}${text}"

no_server_event : Provider.Profile, Str -> Str
no_server_event = |provider, url|
	if provider.waits {
		"No llama.cpp server at ${url}"
	} else {
		"No server at ${url}."
	}

keys_hint : Str
keys_hint = "Enter keeps the current value, Ctrl+C cancels."

## `yes or no`.
either : List(Str) -> Str
either = |words| Str.join_with(words, " or ")

waiting_in_setup : U64 -> Str
waiting_in_setup = |seconds| waiting(seconds, "Ctrl+C to change the URL")

waiting_for_server : U64 -> Str
waiting_for_server = |seconds| waiting(seconds, "Ctrl+C to change settings")

## `◌ waiting for the server… 12s (Ctrl+C to change settings)`.
waiting : U64, Str -> Str
waiting = |seconds, keys|
	"${View.going("waiting for the server…")}${Ansi.dim(" ${seconds.to_str()}s (${keys})")}"

## Unloaded and unsupported models get no word.
status_word : Models.Status -> Try(Str, [Unloaded])
status_word = |status|
	match status {
		Loaded => Ok("loaded")
		Loading => Ok("loading")
		Other(word) => Ok(word)
		Unloaded | Unsupported => Err(Unloaded)
	}

widest : List(Str) -> U64
widest = |texts| {
	var $width = 0.U64
	for text in texts {
		$width = if (text.count_utf8_bytes() > $width) text.count_utf8_bytes() else $width
	}
	$width
}

pad_left : Str, U64 -> Str
pad_left = |text, width| "${Str.repeat(" ", width - text.count_utf8_bytes())}${text}"

pad_right : Str, U64 -> Str
pad_right = |text, width| "${text}${Str.repeat(" ", width - text.count_utf8_bytes())}"

## `View.error` is unannotated, so methods on its payloads need annotated helpers.
status_code : U16 -> Str
status_code = |code| code.to_str()

at_line : U64 -> Str
at_line = |line| "nido.conf, line ${line.to_str()}"

env_at_line : U64 -> Str
env_at_line = |line| ".env, line ${line.to_str()}"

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

model = |name, state| { id: "id-${name}", name, status: state, context_size: Err(Unknown), chat: True }

# Shared

expect View.rail == "${Ansi.dim("│")} "

expect View.busy_line("thinking…", "") == "${Ansi.clear_line}${View.accent("◌ thinking…")}"

# Start-up

expect View.connecting("http://127.0.0.1:9931/v1") == "${Ansi.bold("nido")}${dot}${Ansi.dim("connecting to 127.0.0.1:9931…")}"

expect
	View.wait_event(ServerDown("http://x/v1", Provider.llama_cpp))
		== "${View.nido}\nNo llama.cpp server at http://x/v1\n${Ansi.dim("Start llama-server, or change url in nido.conf.")}\n${View.going("waiting for the server…")}${Ansi.dim(" 0s (Ctrl+C to change settings)")}"

expect
	View.wait_event(ServerDown("https://x/v1", Provider.opencode_zen))
		== "${View.nido}\nNo server at https://x/v1.\n${Ansi.dim("Check url and api_key in nido.conf and .env.")}\n${View.going("waiting for the server…")}${Ansi.dim(" 0s (Ctrl+C to change settings)")}"

expect View.wait_event(StillDown(14)) == "${Ansi.clear_line}${View.going("waiting for the server…")}${Ansi.dim(" 14s (Ctrl+C to change settings)")}"

expect View.wait_event(Loading("q", 12)) == "${Ansi.clear_line}${View.going("loading q…")}${Ansi.dim(" 12s")}"

expect View.window_title({ provider: "OpenCode Zen", model: "B", folder: "C:\\x" }) == Ansi.title("nido · OpenCode Zen · B — C:\\x")

expect
	View.title({ provider: "llama.cpp", model: "B", folder: "C:\\x" })
		== "${Ansi.title("nido · llama.cpp · B — C:\\x")}${Ansi.clear_line}${Ansi.bold("nido")}${dot}llama.cpp · B\n${Ansi.dim("C:\\x")}\n\n${Ansi.dim("Type a message, or /help for commands.")}"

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

# Picker

expect
	View.picker([model("lfm", Loaded), model("qwen3-8b", Loaded), model("mini", Unloaded)], Ok(model("qwen3-8b", Loaded)))
		== Str.join_with(
			[
				"",
				"  1  lfm       ${Ansi.dim("loaded")}",
				"${View.accent("▸")} ${Ansi.bold("2")}  ${Ansi.bold("qwen3-8b")}  ${Ansi.dim("loaded")}",
				"  3  mini",
				Ansi.dim("Pick a model by number, or press Enter to keep qwen3-8b."),
			],
			"\n",
		)

expect View.picker([model("a", Loading)], Err(None)) == "\n  1  a  ${Ansi.dim("loading")}\n${Ansi.dim("Pick a model by number.")}"

# Sessions

summary = |id, title, messages, updated_ms, model_name| {
	id,
	title,
	messages,
	updated_ms,
	model: model_name,
}

expect View.sessions([], Err(Unsaved), 0) == Ansi.dim("No saved sessions yet.")

expect
	View.sessions(
		[
			summary(12, "Fix the parser bug", 14, 0, "lfm3-1.7b"),
			summary(9, "Other", 1, 0, "m"),
		],
		Ok(12),
		120000,
	)
		== Str.join_with(
			[
				"sessions",
				"${View.accent("▸")} ${Ansi.bold("12")}  ${Ansi.bold("Fix the parser bug")} ${Ansi.dim("· 14 messages · 2m ago · lfm3-1.7b")}",
				"   9  Other ${Ansi.dim("· 1 message · 2m ago · m")}",
			],
			"\n",
		)

expect View.resumed(12, "Fix the parser bug", 14) == "Resumed #12 · Fix the parser bug · 14 messages."

expect View.resumed(9, "Other", 1) == "Resumed #9 · Other · 1 message."

expect View.sessions_hint == Ansi.dim("Pick a session by id, or press Enter to keep the current session.")

expect View.session_missing(12) == Ansi.dim("No saved session #12.")

expect View.sessions_off("locked") == Ansi.dim("Sessions are off: locked")

# Setup

expect View.options("thinking", [("full", "streamed"), ("collapsed", "one line")], "collapsed") == "\nthinking\n  1  full       ${Ansi.dim("streamed")}\n${View.accent("▸")} ${Ansi.bold("2")}  ${Ansi.bold("collapsed")}  ${Ansi.dim("one line")}"

expect View.options("statistics", [("yes", ""), ("no", "")], "yes") == "\nstatistics\n${View.accent("▸")} ${Ansi.bold("1")}  ${Ansi.bold("yes")}\n  2  no"

expect View.connected("http://h/v1", 1) == "${Ansi.clear_line}${Ansi.dim("Connected to http://h/v1 · 1 model.")}"

expect View.provider_switched({ label: "OpenCode Zen", host: "opencode.ai" }, "qwen3") == "${Ansi.clear_line}${Ansi.dim("Switched to OpenCode Zen · qwen3. The conversation will now be sent to opencode.ai.")}"

expect View.url_question(Provider.llama_cpp, "http://127.0.0.1:9931/v1") == "\nllama.cpp server URL ${Ansi.dim("(Enter keeps http://127.0.0.1:9931/v1)")}"

expect View.key_question(Provider.opencode_zen, "OPENCODE_API_KEY") == "\nOpenCode Zen API key ${Ansi.dim("(stored in .env as OPENCODE_API_KEY)")}"

expect View.error(EnvSaveFailed("denied")) == "Could not save .env: denied"

# Commands and errors

expect View.help.contains("${View.accent("/new      ")}${Ansi.dim("start a new conversation")}")

expect View.help.contains("${View.accent("/context  ")}${Ansi.dim("show what the model is given")}")

expect View.help.contains("${View.accent("/model    ")}${Ansi.dim("pick a model")}")

expect View.help.contains("${View.accent("/resume   ")}${Ansi.dim("resume a saved session (or /resume <id>)")}")

expect View.help.contains("${View.accent("/help     ")}${Ansi.dim("list commands and keys")}")

expect View.help.contains("${View.accent("Ctrl+C/D  ")}${Ansi.dim("stop an answer, or quit at the prompt")}")

expect View.block("Saved.") == "\nSaved.\n"

expect View.prompt == "\n${View.accent("›")} "

expect View.unknown_command("/foo") == Ansi.dim("Unknown command: /foo. Try /help.")

expect View.error(BadConfig(BadValue(3, "statistics", ["yes", "no"]))) == "nido.conf, line 3: statistics is yes or no."

expect View.error(BadConfig(EmptyValue(4, "url"))) == "nido.conf, line 4: url cannot be empty."

expect View.error(Broken({ content: "", reasoning: "", tool_calls: [] }, ServerErr("boom"))) == "The server reported an error: boom"

expect View.error(BadStatus(404.U16, "gone")) == "The server answered 404: gone"

expect View.error_for(Provider.llama_cpp, Unreachable("http://x/v1")) == "No llama.cpp server at http://x/v1."

expect View.error_for(Provider.opencode_zen, Unreachable("https://x/v1")) == "No server at https://x/v1.\nCheck url and api_key in nido.conf and .env."

expect status_word(Unsupported) == Err(Unloaded)

expect status_word(Other("warm")) == Ok("warm")
