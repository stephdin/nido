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
	loaded =
		match load!() {
			Ok(found) => found
			Err(message) => {
				Print.error_line!(message)
				return Err(Exit(1))
			}
		}
	{ config, env, endpoint, fresh } = loaded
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
		fresh,
		store_problem: opened.problem,
	}
	Repl.run!(world, ready, options)
}

## What `nido.conf` and `.env` say, and the endpoint they lead to. `Err` is the
## message for the user.
load! = || {
	{ settings, fresh } = ConfigFile.load!() ? |err| ErrorView.error(err)
	env = EnvFile.load!() ? |err| ErrorView.error(err)
	{ provider, url, api_key_env, .. } = settings
	headers =
		Provider.auth_headers(provider, api_key_env, env) ? |MissingKey(name)|
			ErrorView.error(MissingKey(name))
	endpoint = { url, provider, client: HttpTransport.client(headers) }
	Ok({ config: settings, env, endpoint, fresh })
}
