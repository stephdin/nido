import pf.Cmd
import pf.Duration
import pf.Monotonic
import pf.OsStr
import pf.Path
import ./Check
import ./Parse
import ./Tasks

## Runs the benchmark tasks against the compiled nido binary: prepare a project,
## spawn nido, exchange prompt/approvals, and read the checks' files.
Runner :: [].{

	## Where and how one benchmark run talks to nido.
	Config : {
		binary : Str,
		url : Str,
		model : Str,
		timeout_ms : U64,
		startup_ms : U64,
		approval : Str,
	}

	## Run one task in `workdir` and return the parsed turn and file states.
	run_task! : Config, Tasks.Task, Path => Try(Check.Run, [Failed(Str)])
	run_task! = |config, task, workdir| {
		started = Monotonic.now!()
		prepare!(workdir, config, task)?
		child = spawn!(config.binary, workdir)?

		startup = wait_startup!(child, config.startup_ms)
		match startup {
			Err(Failed(message)) => {
				child.close!() ?? {}
				return Err(Failed(message))
			}
			Ok({}) => {}
		}

		turn = run_turn!(child, task.prompt, config.timeout_ms, config.approval)
		child.close!() ?? {}

		clean_transcript = Parse.clean(turn.transcript_bytes)
		started_actions = Parse.parse_started(clean_transcript)
		answer = Parse.extract_answer(clean_transcript)
		usage = Parse.parse_usage(clean_transcript)
		files = read_states!(workdir, Tasks.paths_of(task))

		Ok({
			transcript: clean_transcript,
			answer,
			actions: started_actions.concat(turn.actions),
			files,
			usage_text: usage.text,
			prompt_tokens: usage.prompt_tokens,
			generated_tokens: usage.generated_tokens,
			duration_ms: Monotonic.elapsed!(started).to_millis(),
			timed_out: turn.timed_out,
			process_error: turn.error,
		})
	}
}

## What `run_turn!` gathered before returning.
Turn : {
	transcript_bytes : List(U8),
	actions : List(Parse.Action),
	timed_out : Bool,
	error : Try(Str, [None]),
}

## One stdout event worth handling.
ReadEvent : [Chunk(List(U8)), Quiet, Ended(Str)]

prepare! : Path, Runner.Config, Tasks.Task => Try({}, [Failed(Str)])
prepare! = |workdir, config, task| {
	create_dir!(workdir)?
	write_text!(Path.join(workdir, "nido.conf"), Tasks.config_text(config.url, config.model))?
	for file in task.files {
		target = Path.join(workdir, file.path)
		match parent_of(file.path) {
			Ok(parent) => {
				create_dir!(Path.join(workdir, parent))?
			}
			Err(NoParent) => {}
		}
		write_text!(target, file.content)?
	}
	Ok({})
}

parent_of : Str -> Try(Str, [NoParent])
parent_of = |rel| {
	parts = Str.split_on(rel, "/")
	if parts.len() <= 1 {
		Err(NoParent)
	} else {
		Ok(Str.join_with(parts.take_first(parts.len() - 1), "/"))
	}
}

create_dir! : Path => Try({}, [Failed(Str)])
create_dir! = |path|
	match Path.create_all!(path) {
		Ok({}) => Ok({})
		Err(PathErr(err, failed)) =>
			Err(Failed("Could not create ${Path.display(failed)}: ${err.to_str()}"))
	}

write_text! : Path, Str => Try({}, [Failed(Str)])
write_text! = |path, content|
	match Path.write_utf8!(path, content) {
		Ok({}) => Ok({})
		Err(PathErr(err, failed)) =>
			Err(Failed("Could not write ${Path.display(failed)}: ${err.to_str()}"))
	}

spawn! : Str, Path => Try(Cmd.Child, [Failed(Str)])
spawn! = |binary, workdir|
	match Cmd.new(OsStr.from_str(binary))
		.stdin(Pipe)
		.stdout(Pipe)
		.stderr(MergeWithStdout)
		.manage_tree(True)
		.cwd(workdir)
		.spawn!() {
		Ok(child) => Ok(child)
		Err(CmdErr(err)) => Err(Failed("Could not start nido: ${err.to_str()}"))
		Err(Interrupted) => Err(Failed("Start-up was interrupted."))
	}

read_event! : Cmd.Child => ReadEvent
read_event! = |child|
	match child.read!(Duration.millis(200)) {
		Ok(Stdout(bytes)) => Chunk(bytes)
		Ok(Stderr(bytes)) => Chunk(bytes)
		Err(EndOfInput) => Ended("nido exited during the turn")
		Err(Closed) => Ended("the nido process was closed")
		Err(Interrupted) => Ended("interrupted")
		Err(CmdErr(err)) if err == IOErr(TimedOut) => Quiet
		Err(CmdErr(err)) => Ended("could not read nido's output: ${err.to_str()}")
	}

write_line! : Cmd.Child, Str => {}
write_line! = |child, text| {
	child.write_utf8!(text.concat("\n"), Duration.seconds(10)) ?? {}
}

wait_startup! : Cmd.Child, U64 => Try({}, [Failed(Str)])
wait_startup! = |child, timeout_ms| {
	started = Monotonic.now!()
	var $pending = []
	while True {
		match read_event!(child) {
			Chunk(bytes) => {
				$pending = $pending.concat(bytes)
				match Parse.find_marker($pending) {
					Ok(found) =>
						match found.kind {
							Prompt => return Ok({})
							_ => return Err(Failed("nido asked for input during start-up"))
						}
					Err(None) => {}
				}
			}
			Quiet => {}
			Ended(message) => {
				output = Parse.clean($pending).trim()
				return Err(Failed("${message} during start-up. ${output}"))
			}
		}
		if Monotonic.elapsed!(started).to_millis() >= timeout_ms {
			return Err(Failed("start-up timed out after ${seconds_text(timeout_ms)}"))
		}
	}
}

run_turn! : Cmd.Child, Str, U64, Str => Turn
run_turn! = |child, prompt, timeout_ms, approval| {
	write_line!(child, prompt)
	started = Monotonic.now!()
	var $pending = []
	var $transcript = []
	var $actions = []
	while True {
		match read_event!(child) {
			Chunk(bytes) => {
				$pending = $pending.concat(bytes)
				match Parse.find_marker($pending) {
					Ok({ kind, before, after }) => {
						$transcript = $transcript.concat(before)
						$pending = after
						match kind {
							Prompt => return turn($transcript, $actions, Done)
							Approve => {
								$transcript = $transcript.concat("allow? ".to_utf8())
								$actions = $actions.concat(approved(before, approval))
								write_line!(child, approval)
							}
							Why => {
								$transcript = $transcript.concat("why deny? ".to_utf8())
								write_line!(child, "")
							}
						}
					}
					Err(None) => {}
				}
			}
			Quiet => {}
			Ended(message) =>
				return turn($transcript.concat($pending), $actions, Died(message))
		}
		if Monotonic.elapsed!(started).to_millis() >= timeout_ms {
			return turn($transcript.concat($pending), $actions, TimedOut(timeout_ms))
		}
	}
}

## A turn that is over, and how it ended.
turn : List(U8), List(Parse.Action), [Done, Died(Str), TimedOut(U64)] -> Turn
turn = |transcript_bytes, actions, ending|
	match ending {
		Done => { transcript_bytes, actions, timed_out: False, error: Err(None) }
		Died(message) => { transcript_bytes, actions, timed_out: False, error: Ok(message) }
		TimedOut(limit_ms) => {
			error = Ok("turn timed out after ${seconds_text(limit_ms)}")
			{ transcript_bytes, actions, timed_out: True, error }
		}
	}

## The action previewed above `allow?`, if the answer lets it run.
approved : List(U8), Str -> List(Parse.Action)
approved = |preview, approval| {
	if approval == "n" {
		return []
	}
	match Parse.parse_preview_action(Parse.clean(preview), True) {
		Ok(action) => [action]
		Err(_) => []
	}
}

seconds_text : U64 -> Str
seconds_text = |ms| {
	seconds = (ms + 999) // 1000
	if seconds == 1 {
		"1s"
	} else {
		"${seconds.to_str()}s"
	}
}

read_states! : Path, List(Str) => List({ path : Str, content : Try(Str, [Missing]) })
read_states! = |workdir, paths| {
	var $states = []
	for path in paths {
		content =
			match Path.read_utf8!(Path.join(workdir, path)) {
				Ok(text) => Ok(text)
				Err(_) => Err(Missing)
			}
		$states = $states.append({ path, content })
	}
	$states
}

# Tests

expect parent_of("src/a.txt") == Ok("src")

expect parent_of("a.txt") == Err(NoParent)

expect seconds_text(240000) == "240s"

expect seconds_text(1) == "1s"
