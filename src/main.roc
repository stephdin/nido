app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Env
import pf.Path
import pf.Signal
import pf.Stderr
import pf.Stdout
import ./adapters/Clock
import ./adapters/Config
import ./adapters/Files
import ./adapters/HttpTransport
import ./agent/Session
import ./cli/Ansi
import ./cli/Repl
import ./cli/View

## The composition root: plug the adapters into the ports, start the REPL.
main! = |_args| {
	# Ctrl+C interrupts the blocking call instead of ending the program.
	Signal.catch!([Interrupt]) ?? {}

	Stdout.write!(Ansi.clear_screen)?
	config = match Config.load!() {
		Ok(value) => value
		Err(err) => {
			Stderr.line!(View.error(err))?
			return Err(Exit(1))
		}
	}

	# The status line shows while connecting; the title or the error replaces it.
	Stdout.write!(View.connecting(config.url))?
	client = { base_url: config.url, send!: HttpTransport.send!, stream!: HttpTransport.stream! }
	files = { read_file!: Files.read_file!, list_dir!: Files.list_dir! }
	ports = { client, files, now!: Clock.now!, ms!: Clock.ms!, sleep!: Clock.sleep! }
	deps = match Session.connect!(ports, |event| Stdout.write!(View.connect_event(event)) ?? {}) {
		Ok(value) => value
		# Ctrl+C: leave quietly, on a new line.
		Err(Interrupted) => {
			Stdout.line!("")?
			return Ok({})
		}
		Err(err) => {
			Stdout.line!(View.not_connected)?
			Stderr.line!(View.error(err))?
			return Err(Exit(1))
		}
	}

	folder =
		match Env.cwd!() {
			Ok(path) => Path.display(path)
			Err(_) => "."
		}
	Stdout.line!(View.title({ model: deps.model, folder }))?
	Repl.run!(deps)
}
