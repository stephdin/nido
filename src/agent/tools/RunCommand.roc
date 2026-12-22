import ../Tool

## The `run_command` tool: its entry in `Tools.all`, the argument check and
## the text for the model.
RunCommand :: [].{

	## The kept output of a command: its head and tail, and how many bytes
	## between them were dropped. With nothing dropped, head holds it all.
	Output : {
		head : Str,
		tail : Str,
		dropped : U64,
	}

	## How a command ended, from `Tools.Shell.run!`. `TimedOut` and `Stopped`
	## (Ctrl+C) hold the output so far.
	Outcome : Try(
		{ status : [Exited(I32), Signaled(I32)], output : Output },
		[TimedOut(Output), Stopped(Output), Failed(Str)],
	)

	## A safety net for when nobody watches; Ctrl+C is the real stop.
	timeout_ms : U64
	timeout_ms = 600000

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "run shell commands",
		verb: "run",
		doing: "running",
		default: Ask,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"Run a shell command in the project folder and get its output and exit code.",
					"Run commands that finish; don't start servers or watchers.",
				]),
				parameters: {
					type: "object",
					properties: { command: Tool.string("The command line to run.") },
					required: ["command"],
				},
			},
		}),
	}

	## The command to run, or the message for the model.
	parse : Str -> Try(Str, Str)
	parse = |arguments| {
		args : { command : Str }
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid(arguments))
			}
		command = args.command.trim()
		if command.is_empty() {
			return Err("The command is empty. Give a command line like: ls src")
		}
		Ok(command)
	}

	## The text the model gets back: how it ended first, then the output.
	result : Outcome -> Str
	result = |outcome|
		match outcome {
			Ok({ status, output }) => {
				ending =
					match status {
						Exited(code) => "Exit code ${code.to_str()}."
						Signaled(signal) => "Killed by signal ${signal.to_str()}."
					}
				with_output(ending, output)
			}
			Err(TimedOut(output)) => with_output(timed_out, output)
			Err(Stopped(output)) => with_output("The user stopped the command.", output)
			Err(Failed(message)) => "Could not run the command: ${message}."
		}
}

name : Str
name = "run_command"

## JSON that stops before its end was cut off by the output limit.
invalid : Str -> Str
invalid = |arguments|
	if arguments.trim().ends_with("}") {
		"Invalid arguments for run_command. Send {\"command\": \"<command line>\"}."
	} else {
		"The arguments were cut off. Send a shorter command."
	}

## What the model reads when a command ran into `timeout_ms`.
timed_out : Str
timed_out =
	Tool.sentences([
		"Stopped after ${(RunCommand.timeout_ms // 60000).to_str()} minutes.",
		"Don't start servers or watchers; run commands that finish.",
	])

## The kept output with a line where bytes between the head and tail were cut.
output_text : Output -> Str
output_text = |output|
	if output.dropped == 0 {
		output.head.concat(output.tail)
	} else {
		marker = "[… ${output.dropped.to_str()} bytes cut …]"
		before = if (output.head.ends_with("\n")) output.head else output.head.concat("\n")
		after = if (output.tail.starts_with("\n")) output.tail else "\n${output.tail}"
		"${before}${marker}${after}"
	}

with_output : Str, Output -> Str
with_output = |ending, output| {
	text = output_text(output)
	if text.trim().is_empty() {
		"${ending} No output."
	} else {
		"${ending}\n${cut(text.trim_end())}"
	}
}

## Lines kept from the start and from the end of long output. The end
## matters most: the summary, the last error.
head_lines : U64
head_lines = 20

tail_lines : U64
tail_lines = 80

## The first and last lines of long output, with a note on how many were cut.
cut : Str -> Str
cut = |output| {
	lines = Str.split_on(Str.replace_each(output, "\r\n", "\n"), "\n")
	total = lines.len()
	if total <= head_lines + tail_lines {
		return Str.join_with(lines, "\n")
	}
	left_out = total - head_lines - tail_lines
	head = lines.take_first(head_lines)
	tail = lines.drop_first(total - tail_lines)
	Str.join_with(head.append("[… ${left_out.to_str()} lines cut …]").concat(tail), "\n")
}

# Tests

# An output with all its text in the head.
output = |text| { head: text, tail: "", dropped: 0 }

# The numbers from 1 to `n`, one per line.
numbers = |n| {
	var $lines = []
	var $i = 0.U64
	while $i < n {
		$i = $i + 1
		$lines = $lines.append($i.to_str())
	}
	Str.join_with($lines, "\n")
}

expect RunCommand.tool.definition.starts_with("{\"function\":{\"description\":\"Run a shell command")

expect RunCommand.parse("{\"command\":\" ls src \"}") == Ok("ls src")

expect RunCommand.parse("{\"command\":\"\"}") == Err("The command is empty. Give a command line like: ls src")

expect RunCommand.parse("{\"cmd\":\"ls\"}") == Err("Invalid arguments for run_command. Send {\"command\": \"<command line>\"}.")

expect RunCommand.parse("{\"command\":\"ls") == Err("The arguments were cut off. Send a shorter command.")

expect RunCommand.result(Ok({ status: Exited(0), output: output("a\nb\n") })) == "Exit code 0.\na\nb"

expect RunCommand.result(Ok({ status: Exited(2), output: output("") })) == "Exit code 2. No output."

expect RunCommand.result(Err(TimedOut(output("x")))) == "Stopped after 10 minutes. Don't start servers or watchers; run commands that finish.\nx"

expect RunCommand.result(Err(Stopped(output("")))) == "The user stopped the command. No output."

# Bytes dropped between the head and tail show as a marked line before the line cut.
expect RunCommand.result(Ok({ status: Exited(0), output: { head: "a\n", tail: "z\n", dropped: 1234 } })) == "Exit code 0.\na\n[… 1234 bytes cut …]\nz"

expect output_text({ head: "a", tail: "b", dropped: 0 }) == "ab"

expect output_text({ head: "a", tail: "b", dropped: 27 }) == "a\n[… 27 bytes cut …]\nb"

expect output_text({ head: "a\n", tail: "\nb", dropped: 1 }) == "a\n[… 1 bytes cut …]\nb"

expect RunCommand.result(Err(Failed("bash not found"))) == "Could not run the command: bash not found."

expect cut(numbers(100)) == numbers(100)

# 1000 lines: 1 to 20, a note, 921 to 1000.
expect {
	lines = Str.split_on(cut(numbers(1000)), "\n")
	lines.len() == 101 and lines.get(19) == Ok("20") and lines.get(20) == Ok("[… 900 lines cut …]") and lines.get(21) == Ok("921") and lines.last() == Ok("1000")
}

expect cut("a\r\nb") == "a\nb"
