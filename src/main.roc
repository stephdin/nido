app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Signal
import ./adapters/Clock
import ./adapters/ConfigFile
import ./adapters/EnvFile
import ./adapters/Files
import ./adapters/HttpTransport
import ./adapters/Project
import ./adapters/Random
import ./adapters/Shell
import ./adapters/TranscriptStore
import ./cli/Approve
import ./cli/Print
import ./cli/Repl
import ./cli/views/ErrorView
import ./llm/Provider

## The composition root: plug the adapters into the ports, start the REPL.
main! = |_args| {
	# Ctrl+C interrupts the blocking call instead of ending the program.
	Signal.catch!([Interrupt]) ?? {}

	Print.clear!()
	loaded = match ConfigFile.load!() {
		Ok(value) => value
		Err(err) => {
			Print.error_line!(ErrorView.error(err))
			return Err(Exit(1))
		}
	}

	config = loaded.settings
	env =
		match EnvFile.load!() {
			Ok(map) => map
			Err(err) => {
				Print.error_line!(ErrorView.error(err))
				return Err(Exit(1))
			}
		}
	headers =
		match Provider.auth_headers(config.provider, config.api_key_env, env) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Print.error_line!(ErrorView.error(MissingKey(name)))
				return Err(Exit(1))
			}
		}
	endpoint = {
		url: config.url,
		provider: config.provider,
		client: HttpTransport.client(headers),
	}
	ports = {
		endpoint,
		client_for: HttpTransport.client,
		files: Files.port,
		shell: Shell.detect!(),
		clock: Clock.port,
		random: Random.port,
		project: Project.port!(),
		approve!: Approve.ask!,
	}
	opened = TranscriptStore.open!()
	world = { config: ConfigFile.save, env: EnvFile.save, store: opened.store }
	ready = { ports, display: config.display, env, api_key_env: config.api_key_env }
	options = {
		preferred: config.model,
		permissions: config.permissions,
		fresh: loaded.fresh,
		store_problem: opened.problem,
	}
	Repl.run!(world, ready, options)
}
