app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Signal
import pf.Stderr
import pf.Stdout
import ./adapters/Clock
import ./adapters/ConfigFile
import ./adapters/EnvFile
import ./adapters/Files
import ./adapters/HttpTransport
import ./adapters/Project
import ./adapters/Random
import ./adapters/Shell
import ./adapters/TranscriptStore
import ./cli/Ansi
import ./cli/Approve
import ./cli/Repl
import ./cli/View
import ./llm/Provider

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
	env =
		match EnvFile.load!() {
			Ok(map) => map
			Err(err) => {
				Stderr.line!(View.error(err))?
				return Err(Exit(1))
			}
		}
	headers =
		match Provider.auth_headers(config.provider, config.api_key_env, env) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Stderr.line!(View.error(MissingKey(name)))?
				return Err(Exit(1))
			}
		}
	# `client_for` builds clients for a URL and its auth headers.
	client_for = |url, request_headers|
		HttpTransport.client({ base_url: url, headers: request_headers })
	endpoint = {
		url: config.url,
		provider: config.provider,
		client: client_for(config.url, headers),
	}
	save = { config: ConfigFile.save, env: EnvFile.save }
	ports = {
		endpoint,
		client_for,
		files: Files.port,
		shell: Shell.detect!(),
		clock: Clock.port,
		random: Random.port,
		project: Project.port!(),
		approve!: Approve.ask!,
	}
	options = {
		preferred: config.model,
		api_key_env: config.api_key_env,
		env,
		display: config.display,
		permissions: config.permissions,
		fresh: loaded.fresh,
	}
	opened = TranscriptStore.open!()
	Repl.run!(ports, save, opened.store, opened.problem, options)
}
