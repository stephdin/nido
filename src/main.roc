app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Signal
import pf.Stderr
import pf.Stdout
import ./adapters/Clock
import ./adapters/ConfigFile
import ./adapters/Files
import ./adapters/HttpTransport
import ./adapters/Project
import ./adapters/Shell
import ./adapters/TranscriptStore
import ./cli/Ansi
import ./cli/Approve
import ./cli/Repl
import ./cli/View

## The composition root: plug the adapters into the ports, start the REPL.
main! = |_args| {
	# Ctrl+C interrupts the blocking call instead of ending the program.
	Signal.catch!([Interrupt]) ?? {}

	Stdout.write!(Ansi.clear_screen)?
	loaded = match ConfigFile.load!() {
		Ok(value) => value
		Err(err) => {
			Stderr.line!(View.error(err))?
			return Err(Exit(1))
		}
	}

	config = loaded.settings
	save = ConfigFile.save
	ports = {
		client: HttpTransport.client(config.url),
		client_for: HttpTransport.client,
		files: Files.port,
		shell: Shell.detect!(),
		clock: Clock.port,
		project: Project.port!(),
		approve!: Approve.ask!,
	}
	options = {
		preferred: config.model,
		display: config.display,
		permissions: config.permissions,
		fresh: loaded.fresh,
	}
	opened = TranscriptStore.open!()
	Repl.run!(ports, save, opened.store, opened.problem, options)
}
