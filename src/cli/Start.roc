import pf.Stderr
import pf.Stdout
import ./Ansi
import ./Picker
import ./View
import ../agent/Server
import ../agent/Session
import ../config/Config

## Start-up: wait for the server, then use the preferred model or let the user pick one.
Start :: [].{

	## Errors are printed here. `Quit` is Ctrl+C or Ctrl+D.
	run! : Session.Ports, Config.Save, Try(Str, [Unset]) => Try(Session.Active, [Quit, Failed])
	run! = |ports, save, preferred| {
		Stdout.write!(View.connecting(ports.client.base_url)) ?? {}
		models =
			match Server.connect!(ports, on_wait!) {
				Ok(list) => list
				Err(Interrupted) => return Err(Quit)
				Err(err) => {
					Stdout.line!(View.nido) ?? {}
					return failed!(err)
				}
			}

		var $next = Server.start(models, preferred)
		var $picked = False
		while True {
			model =
				match $next {
					Ok(m) => m
					Err(Pick) => {
						# The first time, the name replaces the connecting line.
						if !$picked {
							Stdout.write!(View.nido) ?? {}
						}
						$picked = True
						match Picker.pick!(ports, Err(None)) {
							Ok(m) => m
							Err(Failed) => return Err(Failed)
							Err(Quit) | Err(Cancelled) => return Err(Quit)
						}
					}
				}

			match Server.select!(ports, model, on_wait!) {
				Ok(active) => {
					(save.model!)(active.model.id) ?? {}
					# After a pick, the title starts on a clean screen.
					if $picked {
						Stdout.write!(Ansi.clear_screen) ?? {}
					}
					return Ok(active)
				}
				Err(Interrupted) => return Err(Quit)
				Err(LoadFailed(name)) => {
					Stdout.write!(Ansi.clear_line) ?? {}
					Stderr.line!(View.error(LoadFailed(name))) ?? {}
					$picked = True
					$next = Err(Pick)
				}
				Err(err) => {
					Stdout.write!(Ansi.clear_line) ?? {}
					return failed!(err)
				}
			}
		}
	}

	## Prints the status line for each `Server.WaitEvent`.
	on_wait! : Server.WaitEvent => {}
	on_wait! = |event| Stdout.write!(View.wait_event(event)) ?? {}
}

failed! = |err| {
	Stderr.line!(View.error(err)) ?? {}
	Err(Failed)
}
