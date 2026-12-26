import ./Parse
import ./Tasks

## What the benchmark checks after a turn, and the errors it reports. Pure:
## file states are read by the runner and passed in.
Check :: [].{

	## The result of one task turn, already parsed.
	Run : {
		transcript : Str,
		answer : Str,
		actions : List(Parse.Action),
		files : List({ path : Str, content : Try(Str, [Missing]) }),
		usage_text : Str,
		prompt_tokens : Try(U64, [Unknown]),
		generated_tokens : Try(U64, [Unknown]),
		duration_ms : U64,
		timed_out : Bool,
		process_error : Try(Str, [None]),
	}

	## Everything wrong with a run: how it ended, then each failed check.
	errors : Tasks.Task, Run -> List(Str)
	errors = |task, run| {
		var $errors = []
		if run.timed_out {
			$errors = $errors.append("timed out")
		}
		match run.process_error {
			Ok(message) if !message.is_empty() => {
				$errors = $errors.append(message)
			}
			_ => {}
		}
		for check in task.checks {
			match check_error(check, run) {
				Ok({}) => {}
				Err(message) => {
					$errors = $errors.append(message)
				}
			}
		}
		$errors
	}
}

used : List(Parse.Action), Str, Str -> Bool
used = |actions, tool, detail|
	actions
		.keep_if(|action| action.tool == tool and action.detail.contains(detail))
		.len() > 0

state_of : List({ path : Str, content : Try(Str, [Missing]) }), Str -> Try(Str, [Missing])
state_of = |files, path| {
	var $found = Err(Missing)
	for file in files {
		if file.path == path {
			$found = file.content
		}
	}
	$found
}

check_error : Tasks.Check, Check.Run -> Try({}, Str)
check_error = |check, run|
	match check {
		Used({ tool, detail }) =>
			verify(
				used(run.actions, tool, detail),
				"did not run or get approval for ${tool} on ${detail}",
			)
		AnyUsed(options) => {
			choices = options.map(|o| "${o.tool} on ${o.detail}")
			verify(
				options.any(|o| used(run.actions, o.tool, o.detail)),
				"did not use any of: ${Str.join_with(choices, ", ")}",
			)
		}
		NoTools => {
			names = run.actions.map(|action| action.tool)
			verify(names.is_empty(), "used tools unexpectedly: ${Str.join_with(names, ", ")}")
		}
		File({ path, content }) => {
			actual = content_of(run, path)?
			verify(actual == content, wrong_content(path, actual, content))
		}
		FileTrimmed({ path, content }) => {
			actual = content_of(run, path)?
			verify(actual.trim_end() == content, wrong_content(path, actual, content))
		}
		FileContains({ path, text }) => {
			actual = content_of(run, path)?
			verify(actual.contains(text), "${path} does not contain ${Str.inspect(text)}")
		}
		Present(path) => content_of(run, path).map_ok(|_| {})
		Missing(path) => verify(content_of(run, path).is_err(), "${path} still exists")
		AnswerHas(needle) => verify(run.answer.contains(needle), no_answer(run, needle))
		AnswerHasIgnoreCase(needle) => {
			answer = run.answer.with_ascii_lowercased()
			verify(answer.contains(needle.with_ascii_lowercased()), no_answer(run, needle))
		}
		TranscriptHas(needle) =>
			verify(
				run.transcript.contains(needle),
				"transcript did not contain ${Str.inspect(needle)}",
			)
	}

verify : Bool, Str -> Try({}, Str)
verify = |holds, error| if (holds) Ok({}) else Err(error)

content_of : Check.Run, Str -> Try(Str, Str)
content_of = |run, path| state_of(run.files, path).map_err(|_| "${path} is missing")

wrong_content : Str, Str, Str -> Str
wrong_content = |path, actual, expected|
	"${path} has wrong content: ${Str.inspect(actual)}, expected ${Str.inspect(expected)}"

no_answer : Check.Run, Str -> Str
no_answer = |run, needle|
	"answer did not contain ${needle} (answer=${Str.inspect(run.answer)})"

# Tests

base_run : Check.Run
base_run = {
	transcript: "",
	answer: "",
	actions: [],
	files: [],
	usage_text: "",
	prompt_tokens: Err(Unknown),
	generated_tokens: Err(Unknown),
	duration_ms: 0,
	timed_out: False,
	process_error: Err(None),
}

sample_task = {
	name: "t",
	description: "",
	prompt: "",
	files: [],
	checks: [
		Used({ tool: "edit_file", detail: "a.txt" }),
		AnswerHas("yes"),
		File({ path: "a.txt", content: "ok\n" }),
		Missing("gone.txt"),
	],
}

expect Check.errors(sample_task, base_run).len() == 3

expect {
	run = {
		..base_run,
		answer: "Yes",
		actions: [{ tool: "edit_file", detail: "a.txt", approved: True }],
		files: [
			{ path: "a.txt", content: Ok("ok\n") },
			{ path: "gone.txt", content: Err(Missing) },
		],
	}
	Check.errors(
		{
			..sample_task,
			checks: [
				Used({ tool: "edit_file", detail: "a.txt" }),
				AnswerHasIgnoreCase("yes"),
				File({ path: "a.txt", content: "ok\n" }),
				Missing("gone.txt"),
			],
		},
		run,
	)
		== []
}

expect {
	run = { ..base_run, actions: [{ tool: "read_file", detail: "a", approved: True }] }
	Check.errors({ ..sample_task, checks: [NoTools] }, run)
		== ["used tools unexpectedly: read_file"]
}

expect {
	run = { ..base_run, files: [{ path: "a.txt", content: Ok("hello from nido") }] }
	Check.errors(
		{ ..sample_task, checks: [FileTrimmed({ path: "a.txt", content: "hello from nido" })] },
		run,
	)
		== []
}

expect {
	run = { ..base_run, files: [{ path: "a.txt", content: Ok("x return a + b\n") }] }
	Check.errors(
		{ ..sample_task, checks: [FileContains({ path: "a.txt", text: "return a + b" })] },
		run,
	)
		== []
}

expect {
	run = { ..base_run, transcript: "PASS\n", answer: "PASS" }
	Check.errors(
		{ ..sample_task, checks: [TranscriptHas("PASS"), AnswerHas("PASS")] },
		run,
	)
		== []
}

expect {
	run = { ..base_run, timed_out: True, process_error: Ok("turn timed out") }
	Check.errors({ ..sample_task, checks: [] }, run) == ["timed out", "turn timed out"]
}

expect {
	run = { ..base_run, actions: [{ tool: "write_file", detail: "calc.py", approved: True }] }
	Check.errors(
		{
			..sample_task,
			checks: [
				AnyUsed([
					{ tool: "edit_file", detail: "calc.py" },
					{ tool: "write_file", detail: "calc.py" },
				]),
			],
		},
		run,
	)
		== []
}
