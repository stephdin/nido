app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Cmd
import pf.Duration
import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.System
import pf.Tcp
import ./FakeServer
import ./Recording
import ./Scenes

## Plays the scenes against a dev build of nido and a fake server, and compares what
## it prints with `expected.txt`: `task transcript`. `--record` rewrites it.
main! = |argv| {
	record = argv.map(|arg| OsStr.to_str_try(arg) ?? "").contains("--record")
	match play_all!() {
		Err(Failed(message)) => {
			Stderr.line!(message)?
			Err(Exit(2))
		}
		Ok(actual) if record => {
			Path.write_utf8!(Path.utf8(expected_path), actual)?
			Stdout.line!("Recorded ${expected_path}.")?
			Ok({})
		}
		Ok(actual) => check!(actual)
	}
}

expected_path : Str
expected_path = "bench/transcript/expected.txt"

## The last run, to diff against the expected one.
actual_path : Str
actual_path = "dist/transcript.txt"

## Longest wait for the next prompt.
prompt_timeout_ms : U64
prompt_timeout_ms = 20000

check! = |actual| {
	Path.write_utf8!(Path.utf8(actual_path), actual)?
	expected = Str.replace_each(Path.read_utf8!(Path.utf8(expected_path))?, "\r\n", "\n")
	match Recording.compare(expected, actual) {
		Ok({}) => {
			Stdout.line!("The transcript matches.")?
			Ok({})
		}
		Err(Differs(found)) => {
			Stdout.line!("The transcript differs at line ${found.line.to_str()}:")?
			Stdout.line!("  expected: ${found.expected}")?
			Stdout.line!("  actual:   ${found.actual}")?
			Stdout.line!("Compare: git diff --no-index ${expected_path} ${actual_path}")?
			Err(Exit(1))
		}
	}
}

## Nido while it runs: what the loop needs to feed it and to answer it.
Stage : {
	child : Cmd.Child,
	listener : Tcp.Listener,
	place : Recording.Place,
}

## Every scene in one temporary project, as one text.
play_all! : () => Try(Str, [Failed(Str)])
play_all! = || {
	cwd = Env.cwd!() ? |_| Failed("The current folder is not available.")
	name = match System.target!().os() {
		Windows(_) => "nido-dev.exe"
		_ => "nido-dev"
	}
	binary = Path.join(Path.join(cwd, "dist"), name)
	if !(Path.is_file!(binary) ?? False) {
		return Err(Failed("nido is not built. Run `task transcript`."))
	}
	listener =
		Tcp.listen!("127.0.0.1", 0, Duration.seconds(5))
			? |_| Failed("The fake server could not start.")
	port = listener.local_port!() ? |_| Failed("The fake server has no port.")
	project =
		Env.create_temp_dir_with_prefix!("nido-transcript-")
			? |_| Failed("Could not create a temporary folder.")
	place = { folder: Path.display(project), port: port.to_str() }

	write!(Path.join(project, "AGENTS.md"), "Answer briefly.\n")?
	played = play_scenes!(binary, project, listener, place)
	Path.delete_all!(project) ?? {}
	played
}

play_scenes! : Path, Path, Tcp.Listener, Recording.Place => Try(Str, [Failed(Str)])
play_scenes! = |binary, project, listener, place| {
	var $texts = []
	for scene in Scenes.all {
		$texts = $texts.append(play!(binary, project, listener, place, scene)?)
	}
	Ok(Str.join_with($texts, "\n"))
}

## One scene: its name, what nido printed with each answer after its prompt,
## and the settings it left in `nido.conf`.
play! : Path, Path, Tcp.Listener, Recording.Place, Scenes.Scene => Try(Str, [Failed(Str)])
play! = |binary, project, listener, place, scene| {
	config_path = Path.join(project, "nido.conf")
	match scene.config {
		Kept => {}
		Written(text) => write!(config_path, with_port(text, place))?
	}
	child =
		Cmd.new(Path.to_os_str(binary))
			.env(OsStr.from_str("OPENCODE_API_KEY"), OsStr.from_str(scene.key))
			.stdin(Pipe)
			.stdout(Pipe)
			.stderr(MergeWithStdout)
			.manage_tree(True)
			.cwd(project)
			.spawn!() ? |_| Failed("nido could not start.")
	stage = { child, listener, place }
	played = play_steps!(stage, scene)
	child.close!() ?? {}
	output = played?
	config = Path.read_utf8!(config_path) ? |_| Failed("${scene.name}: no nido.conf was saved.")
	settings =
		Str.split_on(Str.replace_each(config, "\r", ""), "\n")
			.keep_if(|line| !line.is_empty() and !line.starts_with("#"))
	Ok(
		Str.join_with(
			[
				"══ ${scene.name}",
				Recording.settle(place, output),
				"── nido.conf",
				Recording.settle(place, Str.join_with(settings, "\n")),
				"",
			],
			"\n",
		),
	)
}

## Type each step at the prompt nido waits at, then end the input.
play_steps! : Stage, Scenes.Scene => Try(Str, [Failed(Str)])
play_steps! = |stage, scene| {
	first = until!(stage, FakeServer.start, Prompt, scene.name)?
	var $server = first.server
	var $text = first.text
	for step in scene.steps {
		match step {
			ServerFails => {
				$server = { ..$server, failing: True }
				$text = "${$text}<the server fails>\n"
			}
			ServerRecovers => {
				$server = { ..$server, failing: False }
				$text = "${$text}<the server recovers>\n"
			}
			Type(line) => {
				typed = with_port(line, stage.place)
				send!(stage.child, typed.to_utf8())?
				goal = if (line == "/exit") End else Prompt
				seen = until!(stage, $server, goal, "${scene.name}, after `${line}`")?
				$server = seen.server
				$text = "${$text}${typed}\n${seen.text}"
			}
			Garbled => {
				send!(stage.child, [0xFF])?
				seen = until!(stage, $server, Prompt, "${scene.name}, after a garbled line")?
				$server = seen.server
				$text = "${$text}<garbled>\n${seen.text}"
			}
		}
	}
	if scene.steps.last() == Ok(Type("/exit")) {
		return Ok($text)
	}
	stage.child.close_stdin!() ?? {}
	last = until!(stage, $server, End, "${scene.name}, at the end")?
	Ok("${$text}<end of input>\n${last.text}")
}

send! : Cmd.Child, List(U8) => Try({}, [Failed(Str)])
send! = |child, line|
	child.write_bytes!(line.append('\n'), Duration.seconds(5))
		.map_err(|_| Failed("nido stopped reading its input."))

## Serve requests and collect output until nido waits at a prompt or ends.
until! : Stage, FakeServer.State, [Prompt, End], Str => Try(Seen, [Failed(Str)])
until! = |stage, server, goal, moment| {
	started = Monotonic.now!()
	var $server = server
	var $bytes = []
	while Monotonic.elapsed!(started).to_millis() < prompt_timeout_ms {
		$server = serve!(stage.listener, $server)
		match stage.child.read!(Duration.millis(10)) {
			Ok(Stdout(more)) | Ok(Stderr(more)) => {
				$bytes = $bytes.concat(more)
				if goal == Prompt and ends_with($bytes, prompt_end) {
					return Ok({ server: $server, text: Str.from_utf8_lossy($bytes) })
				}
			}
			Err(EndOfInput) =>
				if goal == End {
					return Ok({ server: $server, text: Str.from_utf8_lossy($bytes) })
				} else {
					output = Str.from_utf8_lossy($bytes)
					return Err(Failed("nido ended early: ${moment}.\n${output}"))
				}
			# Nothing new yet.
			Err(_) => {}
		}
	}
	Err(Failed("nido did not get there in time: ${moment}.\n${Str.from_utf8_lossy($bytes)}"))
}

## What nido printed up to a prompt or its end, and the server after it.
Seen : {
	server : FakeServer.State,
	text : Str,
}

## Every prompt ends in a yellow `›` and a space.
prompt_end : List(U8)
prompt_end = "›\u(1b)[0m ".to_utf8()

ends_with : List(U8), List(U8) -> Bool
ends_with = |bytes, suffix| bytes.take_last(suffix.len()) == suffix

## Answer one waiting request, if there is one.
serve! : Tcp.Listener, FakeServer.State => FakeServer.State
serve! = |listener, server| {
	options = {
		accept_timeout: After(Duration.millis(5)),
		io_timeout: Duration.seconds(5),
	}
	match listener.accept!(options) {
		Err(_) => server
		Ok(connection) =>
			match read_request!(connection) {
				Err(_) => server
				Ok(request) => {
					answered = FakeServer.respond(server, request)
					connection.write_utf8!(answered.response) ?? {}
					answered.state
				}
			}
	}
}

read_request! : Tcp.Connection => Try(FakeServer.Request, [BadRequest])
read_request! = |connection| {
	first = connection.read_line!() ? |_| BadRequest
	words = Str.split_on(first, " ")
	var $length = 0.U64
	var $reading = True
	while $reading {
		header = (connection.read_line!() ? |_| BadRequest).with_ascii_lowercased()
		if header.is_empty() {
			$reading = False
		} else if header.starts_with("content-length:") {
			$length = U64.from_str(header.drop_prefix("content-length:").trim()) ?? 0
		}
	}
	body = connection.read_exactly!($length) ? |_| BadRequest
	Ok({
		method: words.get(0) ?? "",
		path: words.get(1) ?? "",
		body: Str.from_utf8_lossy(body),
	})
}

with_port : Str, Recording.Place -> Str
with_port = |text, place| Str.replace_each(text, "<port>", place.port)

write! : Path, Str => Try({}, [Failed(Str)])
write! = |path, text|
	Path.write_utf8!(path, text).map_err(|_| Failed("Could not write ${Path.display(path)}."))
