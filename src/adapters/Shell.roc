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

## Run `command` with `shell`, stdout and stderr in one stream, no input.
## Reports at most once a second. On Ctrl+C or after `timeout_ms`, the
## command and the processes it started are killed.
run! : Program, Str, U64, ({ ms : U64, output : Str } => {}) => RunCommand.Outcome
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
				return Err(Stopped(""))
			}
		}

	var $bytes = []
	var $reported = 0.U64
	while True {
		ms = Monotonic.elapsed!(started).to_millis()
		if ms >= timeout_ms {
			child.close!() ?? {}
			return Err(TimedOut(Str.from_utf8_lossy($bytes)))
		}
		if ms >= $reported + 1000 {
			on_progress!({ ms, output: Str.from_utf8_lossy($bytes) })
			$reported = ms
		}
		match child.read!(Duration.seconds(1)) {
			Ok(Stdout(piece)) | Ok(Stderr(piece)) => {
				$bytes = $bytes.concat(piece)
			}
			Err(EndOfInput) => {
				match child.wait!() {
					Ok(output) => {
						text = Str.from_utf8_lossy($bytes)
						return Ok({ status: output.status, output: text })
					}
					Err(Interrupted) => {
						_ = Signal.poll!()
						child.close!() ?? {}
						return Err(Stopped(Str.from_utf8_lossy($bytes)))
					}
					Err(CmdErr(err)) => return Err(Failed(err.to_str()))
					Err(Closed) => return Err(Failed("the command was closed"))
				}
			}
			Err(Interrupted) => {
				_ = Signal.poll!()
				child.close!() ?? {}
				return Err(Stopped(Str.from_utf8_lossy($bytes)))
			}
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
