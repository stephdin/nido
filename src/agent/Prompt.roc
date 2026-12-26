import ./Text
import ../llm/Chat

## The system prompt: one short rule per line, for small models, with the
## project instructions when `AGENTS.md` has them.
Prompt :: [].{

	## Project instructions from `AGENTS.md`, fitted to the prompt. `shown_chars`
	## is how much of the file the model got; over the cap, `text` ends with a cut note.
	Instructions : {
		text : Str,
		shown_chars : U64,
		total_chars : U64,
	}

	## What the prompt names: `now` is the start time (ISO 8601 UTC), `shell` the
	## shell commands run in (or none), and `instructions` the fitted `AGENTS.md`.
	Context : {
		now : Str,
		os : Str,
		folder : Str,
		shell : Try(Str, [NoCommands]),
		instructions : Try(Instructions, [Missing]),
	}

	## The system message for a conversation.
	system_message : Context -> Chat.Message
	system_message = |context| System(system(context))

	## The prompt text: the template filled in, then the project instructions.
	system : Context -> Str
	system = |context| {
		lines = Str.split_on(template, "\n")
		kept =
			match context.shell {
				Ok(name) => lines.map(|line| Str.replace_each(line, "{shell}", name))
				Err(NoCommands) => lines.keep_if(|line| !line.contains("{shell}"))
			}
		with_os = Str.replace_each(Str.join_with(kept, "\n"), "{os}", context.os)
		with_folder = Str.replace_each(with_os, "{folder}", context.folder)
		filled = Str.replace_each(with_folder, "{now}", context.now)
		prompt = filled.trim()
		match context.instructions {
			Ok(instructions) =>
				"${prompt}\n\nFollow the project instructions in AGENTS.md:\n${instructions.text}"
			Err(Missing) => prompt
		}
	}

	## The trimmed `AGENTS.md`, or `Missing` when it is empty. Over
	## `max_instructions_chars`, cut at the last line boundary and ended with a note.
	fit_instructions : Str -> Try(Instructions, [Missing])
	fit_instructions = |text| {
		trimmed = text.trim()
		total = Text.char_count(trimmed)
		if total == 0 {
			Err(Missing)
		} else if total <= max_instructions_chars {
			Ok({ text: trimmed, shown_chars: total, total_chars: total })
		} else {
			cut = cut_text(trimmed)
			shown = Text.char_count(cut)
			Ok({
				text: "${cut}\n${cut_note}",
				shown_chars: shown,
				total_chars: total,
			})
		}
	}
}

## The system prompt's fixed rules, one per line; the placeholders are filled in.
template : Str
template =
	\\You are nido, a coding assistant in a terminal.
	\\Answer briefly and directly.
	\\Use plain text. Use Markdown only for code blocks.
	\\Say so when you don't know something.
	\\Reply in the language the user writes in.
	\\The operating system is {os}.
	\\Commands run in {shell}.
	\\The project folder is {folder}.
	\\The conversation started at {now} (UTC).

## Like one `read_file` page: the most of `AGENTS.md` that goes into the prompt.
max_instructions_chars : U64
max_instructions_chars = 32000

## The note on its own line after the part of `AGENTS.md` that was kept.
cut_note : Str
cut_note = "[AGENTS.md is longer; the rest is cut.]"

## The part of `AGENTS.md` the model gets when the file is over the cap: whole
## lines while they fit, or the first `max_instructions_chars` characters of a
## first line that is longer on its own.
cut_text : Str -> Str
cut_text = |text| {
	lines = Str.split_on(text, "\n")
	var $kept = []
	var $used = 0.U64
	var $full = False
	for line in lines {
		if !$full {
			line_chars = Text.char_count(line)
			next = if $kept.is_empty() {
				line_chars
			} else {
				$used + 1 + line_chars
			}
			if next <= max_instructions_chars {
				$kept = $kept.append(line)
				$used = next
			} else {
				$full = True
			}
		}
	}
	if $kept.is_empty() {
		Text.take_chars(text, max_instructions_chars)
	} else {
		Str.join_with($kept, "\n")
	}
}

# Tests

context : Try(Str, [NoCommands]), Try(Prompt.Instructions, [Missing]) -> Prompt.Context
context = |shell, instructions| {
	now: "2026-12-15T09:30:00Z",
	os: "Linux",
	folder: "C:\\src",
	shell,
	instructions,
}

instr : Str, U64, U64 -> Try(Prompt.Instructions, [Missing])
instr = |text, shown, total| Ok({ text, shown_chars: shown, total_chars: total })

expect Prompt.system(context(Ok("bash on Windows"), Err(Missing))).starts_with("You are nido")

expect Prompt.system(context(Ok("bash on Windows"), Err(Missing))).contains("\nThe operating system is Linux.\n")

expect Prompt.system(context(Ok("bash on Windows"), Err(Missing))).contains("\nCommands run in bash on Windows.\n")

expect Prompt.system(context(Ok("bash on Windows"), Err(Missing))).contains("\nThe project folder is C:\\src.\n")

expect Prompt.system(context(Ok("bash on Windows"), Err(Missing))).ends_with("\nThe conversation started at 2026-12-15T09:30:00Z (UTC).")

expect !Prompt.system(context(Err(NoCommands), Err(Missing))).contains("Commands")

expect Prompt.system(context(Err(NoCommands), Err(Missing))).contains("\nThe operating system is Linux.\n")

expect Prompt.system(context(Err(NoCommands), Err(Missing))).contains("\nThe project folder is C:\\src.\n")

expect Prompt.system(context(Err(NoCommands), Err(Missing))).ends_with("\nThe conversation started at 2026-12-15T09:30:00Z (UTC).")

expect !Prompt.system(context(Ok("bash"), Err(Missing))).contains("Follow the project instructions")

expect {
	prompt = Prompt.system(context(Ok("bash"), instr("Be brief.\nUse tabs.", 19, 19)))
	prompt.ends_with("\n\nFollow the project instructions in AGENTS.md:\nBe brief.\nUse tabs.")
}

# Placeholders in AGENTS.md stay literal.
expect {
	prompt = Prompt.system(context(Ok("bash"), instr("At {now} and {folder}.", 22, 22)))
	prompt.ends_with("At {now} and {folder}.")
}

expect Prompt.fit_instructions("  Be brief.  ") == Ok({ text: "Be brief.", shown_chars: 9, total_chars: 9 })

expect Prompt.fit_instructions("") == Err(Missing)

expect Prompt.fit_instructions(" \n\t ") == Err(Missing)

expect max_instructions_chars == 32000

expect {
	text = Str.repeat("x", 32000)
	Prompt.fit_instructions(text) == Ok({ text, shown_chars: 32000, total_chars: 32000 })
}

expect {
	line = Str.repeat("x", 100)
	fitted = Prompt.fit_instructions(Str.repeat("${line}\n", 350))
	kept = Str.repeat("${line}\n", 316).drop_suffix("\n")
	fitted
		== Ok({
			text: "${kept}\n[AGENTS.md is longer; the rest is cut.]",
			shown_chars: 31915,
			total_chars: 35349,
		})
}

expect {
	text = Str.repeat("a", 32001)
	Prompt.fit_instructions(text)
		== Ok({
			text: "${Str.repeat("a", 32000)}\n[AGENTS.md is longer; the rest is cut.]",
			shown_chars: 32000,
			total_chars: 32001,
		})
}

expect {
	text = Str.repeat("é", 32001)
	Prompt.fit_instructions(text)
		== Ok({
			text: "${Str.repeat("é", 32000)}\n[AGENTS.md is longer; the rest is cut.]",
			shown_chars: 32000,
			total_chars: 32001,
		})
}

expect {
	fitted = Prompt.fit_instructions("a\nb\nc")
	match fitted {
		Ok(i) => i.shown_chars == i.total_chars
		Err(_) => False
	}
}
