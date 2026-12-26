import pf.Cmd
import pf.Duration
import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Signal
import pf.System
import ../agent/Tools
import ../agent/tools/RunCommand

## `Tools.Shell`: commands run in a shell, read in pieces with a tick every second.
Shell :: [].{

	## The shell to use, picked once at start: bash (Git Bash on Windows),
	## else `cmd` on Windows or `sh` elsewhere. On Windows, `bash` on PATH
	## may be WSL's, so only Git for Windows' own is used.
	detect! : () => Tools.Shell
	detect! = || {
		shell = program!()
		run_in! = |command, timeout_ms, on_progress!| run!(shell, command, timeout_ms, on_progress!)
		{ name: shell.name, run!: run_in! }
	}
}

## A shell: the program, its flag for a command line, and a name for the system prompt.
Program : {
	name : Str,
	program : Str,
	flag : Str,
}

program! : () => Program
program! = || {
	match System.target!().os() {
		Windows(_) => {
			# Where Git for Windows installs: for all users, or for one.
			candidates = [
				("ProgramFiles", "Git\\bin\\bash.exe"),
				("ProgramW6432", "Git\\bin\\bash.exe"),
				("LOCALAPPDATA", "Programs\\Git\\bin\\bash.exe"),
			]
			for (env_name, rest) in candidates {
				match Env.var_str!(env_name) {
					Ok(dir) => {
						program = "${dir}\\${rest}"
						if Cmd.check_available!(program) {
							return { name: "bash on Windows", program, flag: "-c" }
						}
					}
					Err(_) => {}
				}
			}
			{ name: "cmd on Windows", program: "cmd", flag: "/c" }
		}
		os => {
			system =
				match os {
					MacOS(_) => "macOS"
					_ => "Linux"
				}
			if Cmd.check_available!("bash") {
				{ name: "bash on ${system}", program: "bash", flag: "-c" }
			} else {
				{ name: "sh on ${system}", program: "sh", flag: "-c" }
			}
		}
	}
}

## Bytes kept from the start of a command's output.
head_bytes : U64
head_bytes = 65536

## Bytes kept from the end of a command's output.
tail_bytes : U64
tail_bytes = 262144

## The bounded output: the first bytes, the last bytes, and how many bytes
## between them were dropped.
Kept : {
	head : List(U8),
	tail : List(U8),
	dropped : U64,
}

empty : Kept
empty = { head: [], tail: [], dropped: 0 }

add : Kept, List(U8) -> Kept
add = |kept, piece| add_with(kept, piece, head_bytes, tail_bytes)

## Add a piece to the bounded buffer: fill the head first, then keep only the
## last `tail_limit` bytes and count the rest as dropped.
add_with : Kept, List(U8), U64, U64 -> Kept
add_with = |kept, piece, head_limit, tail_limit| {
	if piece.is_empty() {
		return kept
	}
	room = if (kept.head.len() >= head_limit) 0.U64 else head_limit - kept.head.len()
	(head, rest) =
		if room == 0 {
			(kept.head, piece)
		} else if piece.len() <= room {
			(kept.head.concat(piece), [])
		} else {
			(kept.head.concat(piece.take_first(room)), piece.drop_first(room))
		}
	if rest.is_empty() {
		return { ..kept, head }
	}
	if rest.len() >= tail_limit {
		excess = kept.tail.len() + rest.len() - tail_limit
		keep = rest.drop_first(rest.len() - tail_limit)
		{ head, tail: keep, dropped: kept.dropped + excess }
	} else {
		combined = kept.tail.concat(rest)
		if combined.len() <= tail_limit {
			{ head, tail: combined, dropped: kept.dropped }
		} else {
			excess = combined.len() - tail_limit
			{ head, tail: combined.drop_first(excess), dropped: kept.dropped + excess }
		}
	}
}

## Decode the bounded buffer for progress or the final result. With nothing
## dropped, head and tail are decoded together so a character split at their
## boundary stays whole.
snapshot : Kept -> RunCommand.Output
snapshot = |kept|
	if kept.dropped == 0 {
		{ head: Str.from_utf8_lossy(kept.head.concat(kept.tail)), tail: "", dropped: 0 }
	} else {
		{
			head: Str.from_utf8_lossy(kept.head),
			tail: Str.from_utf8_lossy(kept.tail),
			dropped: kept.dropped,
		}
	}

Progress : { ms : U64, output : RunCommand.Output }

## Run `command` with `shell`, stdout and stderr in one stream, no input.
## Reports at most once a second. On Ctrl+C or after `timeout_ms`, the
## command and the processes it started are killed.
run! : Program, Str, U64, (Progress => {}) => RunCommand.Outcome
run! = |shell, command, timeout_ms, on_progress!| {
	started = Monotonic.now!()
	child =
		match Cmd.new(OsStr.from_str(shell.program))
			.args([OsStr.from_str(shell.flag), OsStr.from_str(command)])
			.stdin(Null)
			.stdout(Pipe)
			.stderr(MergeWithStdout)
			.manage_tree(True)
			.spawn!() {
			Ok(c) => c
			Err(CmdErr(err)) => return Err(Failed(err.to_str()))
			Err(Interrupted) => {
				_ = Signal.poll!()
				return Err(Stopped(snapshot(empty)))
			}
		}

	var $kept = empty
	var $reported = 0.U64
	while True {
		ms = Monotonic.elapsed!(started).to_millis()
		if ms >= timeout_ms {
			child.close!() ?? {}
			return Err(TimedOut(snapshot($kept)))
		}
		if ms >= $reported + 1000 {
			on_progress!({ ms, output: snapshot($kept) })
			$reported = ms
		}
		match child.read!(Duration.seconds(1)) {
			Ok(Stdout(piece)) | Ok(Stderr(piece)) => {
				$kept = add($kept, piece)
			}
			Err(EndOfInput) => return ended!(child, snapshot($kept))
			Err(Interrupted) => return stopped!(child, snapshot($kept))
			# A second without output: the loop reports and reads again.
			Err(CmdErr(err)) if err == IOErr(TimedOut) => {}
			Err(CmdErr(err)) => {
				child.close!() ?? {}
				return Err(Failed(err.to_str()))
			}
			Err(Closed) => return Err(Failed("the command was closed"))
		}
	}
}

## The output is over: the command's status.
ended! : Cmd.Child, RunCommand.Output => RunCommand.Outcome
ended! = |child, output|
	match child.wait!() {
		Ok(waited) => Ok({ status: waited.status, output })
		Err(Interrupted) => stopped!(child, output)
		Err(CmdErr(err)) => Err(Failed(err.to_str()))
		Err(Closed) => Err(Failed("the command was closed"))
	}

## Ctrl+C: take the signal, then kill the command and what it started.
stopped! : Cmd.Child, RunCommand.Output => RunCommand.Outcome
stopped! = |child, output| {
	_ = Signal.poll!()
	child.close!() ?? {}
	Err(Stopped(output))
}

# Tests

bytes = |text| text.to_utf8()

expect head_bytes == 65536

expect tail_bytes == 262144

expect add_with(empty, bytes("abcdef"), 2, 2) == { head: bytes("ab"), tail: bytes("ef"), dropped: 2 }

# Pieces fill the head first, then the sliding tail.
expect {
	kept = add_with(add_with(empty, bytes("ab"), 1, 2), bytes("cd"), 1, 2)
	kept == { head: bytes("a"), tail: bytes("cd"), dropped: 1 }
}

expect {
	kept = add_with(add_with(add_with(empty, bytes("ab"), 1, 2), bytes("cd"), 1, 2), bytes("ef"), 1, 2)
	kept == { head: bytes("a"), tail: bytes("ef"), dropped: 3 }
}

expect {
	kept = add_with(add_with(add_with(empty, bytes("ab"), 0, 4), bytes("cd"), 0, 4), bytes("ef"), 0, 4)
	kept == { head: [], tail: bytes("cdef"), dropped: 2 }
}

# Nothing dropped: head and tail are decoded together, so a split character stays whole.
expect {
	accent = bytes("é")
	snapshot({ head: accent.take_first(1), tail: accent.drop_first(1), dropped: 0 })
		== { head: "é", tail: "", dropped: 0 }
}

expect snapshot({ head: bytes("a"), tail: bytes("b"), dropped: 5 }) == { head: "a", tail: "b", dropped: 5 }
