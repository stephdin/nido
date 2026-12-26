import ./Ansi
import ./Style
import ../../agent/Text
import ../../agent/Tool
import ../../agent/Transcript
import ../../llm/Models
import ../../llm/Provider

## Lists to pick from: the models, the saved sessions and the questions of
## `/setup` and `/tools`, with the hint and the prompt under each. Pure.
ListView :: [].{

	## Numbered in server order, `▸` and bold on the current model. With a
	## current model, Enter keeps it.
	picker : List(Models.Model), Try(Models.Model, [None]) -> Str
	picker = |models, current| {
		name_width = Style.widest(models.map(|m| m.name))
		number_width = models.len().to_str().count_utf8_bytes()
		var $lines = [""]
		var $n = 0.U64
		for model in models {
			$n = $n + 1
			selected = current.map_ok(|c| c.id) == Ok(model.id)
			marker = if (selected) Style.accent("▸") else " "
			number = Style.pad_left($n.to_str(), number_width)
			number_shown = if (selected) Ansi.bold(number) else number
			name =
				match status_word(model.status) {
					Ok(word) => {
						label = Style.pad_right(model.name, name_width)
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
		id_width = Style.widest(summaries.map(|summary| summary.id.to_str()))
		var $lines = ["sessions"]
		for summary in summaries {
			selected =
				match current {
					Ok(id) => id == summary.id
					Err(Unsaved) => False
				}
			marker = if (selected) Style.accent("▸") else " "
			id_text = Style.pad_left(summary.id.to_str(), id_width)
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
	sessions_prompt = "${Ansi.dim("sessions")} ${Style.accent("›")} "

	sessions_hint : Str
	sessions_hint = Ansi.dim("Pick a session by id, or press Enter to keep the current session.")

	## The prompt for every setup question.
	setup_prompt : Str
	setup_prompt = "${Ansi.dim("setup")} ${Style.accent("›")} "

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
		label_width = Style.widest(items.map(|(label, _)| label))
		var $lines = ["", question]
		var $n = 0.U64
		for (label, note) in items {
			$n = $n + 1
			selected = label == current
			marker = if (selected) Style.accent("▸") else " "
			number = $n.to_str()
			number_shown = if (selected) Ansi.bold(number) else number
			text =
				if note.is_empty() {
					if (selected) Ansi.bold(label) else label
				} else {
					shown = Style.pad_right(label, label_width)
					"${if (selected) Ansi.bold(shown) else shown}  ${Ansi.dim(note)}"
				}
			$lines = $lines.append("${marker} ${number_shown}  ${text}")
		}
		Str.join_with($lines, "\n")
	}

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
	tools_prompt = "${Ansi.dim("tools")} ${Style.accent("›")} "

	## Unlike the chat prompt, so it's clear the line goes to the picker.
	pick_prompt : Str
	pick_prompt = "${Ansi.dim("model")} ${Style.accent("›")} "

	not_listed : Str
	not_listed = Ansi.dim("Type one of the numbers above.")
}

## Unloaded and unsupported models get no word.
status_word : Models.Status -> Try(Str, [Unloaded])
status_word = |status|
	match status {
		Loaded => Ok("loaded")
		Loading => Ok("loading")
		Other(word) => Ok(word)
		Unloaded | Unsupported => Err(Unloaded)
	}

# Tests

model = |name, state| { id: "id-${name}", name, status: state, context_size: Err(Unknown), chat: True }

# Picker

expect
	ListView.picker([model("lfm", Loaded), model("qwen3-8b", Loaded), model("mini", Unloaded)], Ok(model("qwen3-8b", Loaded)))
		== Str.join_with(
			[
				"",
				"  1  lfm       ${Ansi.dim("loaded")}",
				"${Style.accent("▸")} ${Ansi.bold("2")}  ${Ansi.bold("qwen3-8b")}  ${Ansi.dim("loaded")}",
				"  3  mini",
				Ansi.dim("Pick a model by number, or press Enter to keep qwen3-8b."),
			],
			"\n",
		)

expect ListView.picker([model("a", Loading)], Err(None)) == "\n  1  a  ${Ansi.dim("loading")}\n${Ansi.dim("Pick a model by number.")}"

# Sessions

summary = |id, title, messages, updated_ms, model_name| {
	id,
	title,
	messages,
	updated_ms,
	model: model_name,
}

expect ListView.sessions([], Err(Unsaved), 0) == Ansi.dim("No saved sessions yet.")

expect
	ListView.sessions(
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
				"${Style.accent("▸")} ${Ansi.bold("12")}  ${Ansi.bold("Fix the parser bug")} ${Ansi.dim("· 14 messages · 2m ago · lfm3-1.7b")}",
				"   9  Other ${Ansi.dim("· 1 message · 2m ago · m")}",
			],
			"\n",
		)

expect ListView.sessions_hint == Ansi.dim("Pick a session by id, or press Enter to keep the current session.")

# Setup

expect ListView.options("thinking", [("full", "streamed"), ("collapsed", "one line")], "collapsed") == "\nthinking\n  1  full       ${Ansi.dim("streamed")}\n${Style.accent("▸")} ${Ansi.bold("2")}  ${Ansi.bold("collapsed")}  ${Ansi.dim("one line")}"

expect ListView.options("statistics", [("yes", ""), ("no", "")], "yes") == "\nstatistics\n${Style.accent("▸")} ${Ansi.bold("1")}  ${Ansi.bold("yes")}\n  2  no"

expect status_word(Unsupported) == Err(Unloaded)

expect status_word(Other("warm")) == Ok("warm")
