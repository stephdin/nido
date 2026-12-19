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
import ./adapters/Shell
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
	shell = Shell.detect!()
	client_for = |url| { base_url: url, send!: HttpTransport.send!, stream!: HttpTransport.stream! }
	ports = {
		client: client_for(config.url),
		client_for,
		files: { read_file!: Files.read_file!, list_dir!: Files.list_dir!, write_file!: Files.write_file! },
		shell: { name: shell.name, run!: |command, timeout_ms, on_progress!| Shell.run!({ program: shell.program, flag: shell.flag }, command, timeout_ms, on_progress!) },
		now!: Clock.now!,
		ms!: Clock.ms!,
		sleep!: Clock.sleep!,
		save_model!: ConfigFile.save_model!,
		save_settings!: ConfigFile.save_settings!,
		save_permissions!: ConfigFile.save_permissions!,
		approve!: Approve.ask!,
	}
	display = { statistics: config.statistics, thinking: config.thinking }
	Repl.run!(ports, { preferred: config.model, display, permissions: config.permissions, fresh: loaded.fresh })
}
