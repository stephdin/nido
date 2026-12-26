import ./Check
import ./Tasks

## What the benchmark says about each task and the whole suite. Pure.
Report :: [].{

	## One task's result. A task that could not run has only its error.
	Outcome : {
		name : Str,
		duration_ms : U64,
		prompt_tokens : Try(U64, [Unknown]),
		generated_tokens : Try(U64, [Unknown]),
		errors : List(Str),
		answer : Str,
		transcript : Str,
		tools : List(Str),
	}

	outcome_of : Tasks.Task, Try(Check.Run, [Failed(Str)]) -> Outcome
	outcome_of = |task, ran|
		match ran {
			Ok(run) => {
				name: task.name,
				duration_ms: run.duration_ms,
				prompt_tokens: run.prompt_tokens,
				generated_tokens: run.generated_tokens,
				errors: Check.errors(task, run),
				answer: run.answer,
				transcript: run.transcript,
				tools: run.actions.map(|action| action.tool),
			}
			Err(Failed(message)) => {
				name: task.name,
				duration_ms: 0,
				prompt_tokens: Err(Unknown),
				generated_tokens: Err(Unknown),
				errors: [message],
				answer: "",
				transcript: "",
				tools: [],
			}
		}

	passed : Outcome -> Bool
	passed = |outcome| outcome.errors.is_empty()

	## The lines for one task: how it went, its errors and its answer, and with
	## `verbose` the transcript.
	result : Str, Outcome, Bool -> List(Str)
	result = |prefix, outcome, verbose| {
		tools = if (outcome.tools.is_empty()) "none" else Str.join_with(outcome.tools, ",")
		tokens =
			"${known(outcome.prompt_tokens)} in/${known(outcome.generated_tokens)} out"
		time = duration(outcome.duration_ms)
		status = "${prefix}  ${mark(outcome)}  ${time}  tools: ${tools}  ${tokens}"
		answer = shortened(Str.replace_each(outcome.answer, "\n", " "), 100)
		[status]
			.concat(outcome.errors.map(|error| "      - ${error}"))
			.concat(if (answer.is_empty()) [] else ["      answer: ${answer}"])
			.concat(if (verbose) transcript(outcome.transcript) else [])
	}

	## The last lines: the totals, then one line per task.
	summary : List(Outcome), U64 -> List(Str)
	summary = |outcomes, elapsed_ms| {
		count = "${outcomes.keep_if(passed).len().to_str()}/${outcomes.len().to_str()} passed"
		read = thousands(total(outcomes.map(|outcome| outcome.prompt_tokens)))
		generated = thousands(total(outcomes.map(|outcome| outcome.generated_tokens)))
		["", "summary: ${count} · ${duration(elapsed_ms)} · ${read} in / ${generated} out"].concat(
			outcomes.map(
				|outcome| {
					time = duration(outcome.duration_ms)
					tokens = known(outcome.generated_tokens)
					"  ${mark(outcome)}  ${padded(outcome.name)} ${time}  ${tokens} out"
				},
			),
		)
	}

	## `--list`: every task and what it does.
	list : List(Str)
	list = Tasks.all.map(|t| "${padded(t.name)} ${t.description}")
}

mark : Report.Outcome -> Str
mark = |outcome| if (Report.passed(outcome)) "PASS" else "FAIL"

transcript : Str -> List(Str)
transcript = |text|
	["      --- transcript ---"]
		.concat(Str.split_on(text, "\n").map(|line| "      | ${line}"))
		.append("      --- end ---")

## `61.2s` with one decimal.
duration : U64 -> Str
duration = |ms| "${(ms // 1000).to_str()}.${((ms % 1000) // 100).to_str()}s"

known : Try(U64, [Unknown]) -> Str
known = |count|
	match count {
		Ok(n) => thousands(n)
		Err(Unknown) => "?"
	}

## `950`, or `1.9k` from a thousand on.
thousands : U64 -> Str
thousands = |n|
	if n < 1000 {
		n.to_str()
	} else {
		hundreds = (n + 50) // 100
		"${(hundreds // 10).to_str()}.${(hundreds % 10).to_str()}k"
	}

total : List(Try(U64, [Unknown])) -> U64
total = |counts| counts.fold(0, |sum, count| sum + (count ?? 0))

## A task's name, as wide as the longest.
padded : Str -> Str
padded = |text| {
	size = text.count_utf8_bytes()
	"${text}${Str.repeat(" ", if (size < 12) 12 - size else 0)}"
}

shortened : Str, U64 -> Str
shortened = |text, max|
	if text.count_utf8_bytes() <= max {
		text
	} else {
		head = Str.from_utf8_lossy(text.to_utf8().take_first(max)).drop_suffix("\u(fffd)")
		"${head}…"
	}

# Tests

good : Report.Outcome
good = {
	name: "chat",
	duration_ms: 61290,
	prompt_tokens: Ok(1940),
	generated_tokens: Err(Unknown),
	errors: [],
	answer: "a\nb",
	transcript: "x",
	tools: ["grep", "read_file"],
}

expect Report.result("[1/1] chat", good, False) == ["[1/1] chat  PASS  61.2s  tools: grep,read_file  1.9k in/? out", "      answer: a b"]

expect Report.result("p", { ..good, answer: "", tools: [], errors: ["bad"] }, True) == ["p  FAIL  61.2s  tools: none  1.9k in/? out", "      - bad", "      --- transcript ---", "      | x", "      --- end ---"]

expect Report.summary([good, { ..good, errors: ["bad"] }], 500) == ["", "summary: 1/2 passed · 0.5s · 3.9k in / 0 out", "  PASS  chat         61.2s  ? out", "  FAIL  chat         61.2s  ? out"]

expect thousands(999) == "999"

expect shortened("abcd", 3) == "abc…"
