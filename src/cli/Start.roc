import ./Picker
import ./Print
import ./View
import ../agent/Server
import ../agent/Session
import ../config/Config

## Start-up: wait for the server, then use the preferred model or let the user pick one.
Start :: [].{

	## Why start-up stopped. `Settings` is Ctrl+C on the server wait.
	RunErr : [Quit, Failed, Settings]

	## Errors are printed here. `Quit` is Ctrl+C or Ctrl+D; `Settings` asks
	## for setup again when Ctrl+C cuts the server wait.
	run! : Session.Ports, Config.Save, Try(Str, [Unset]) => Try(Session.Active, RunErr)
	run! = |ports, save, preferred| {
		Print.text!(View.connecting(ports.endpoint.url))
		models =
			match Server.connect!(ports, on_wait!) {
				Ok(list) => list
				Err(Interrupted) => {
					Print.clear_line!()
					return Err(Settings)
				}
				Err(err) => {
					Print.line!(View.nido)
					return failed!(ports.endpoint.provider, err)
				}
			}

		var $models = models
		var $next = Server.start(models, preferred)
		var $picked = False
		while True {
			model =
				match $next {
					Ok(m) => m
					Err(Pick) => {
						# The first time, the name replaces the connecting line.
						if !$picked {
							Print.text!(View.nido)
						}
						$picked = True
						match Picker.pick!(ports.endpoint, $models, Err(None)) {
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
						Print.clear!()
					}
					return Ok(active)
				}
				Err(Interrupted) => return Err(Quit)
				Err(LoadFailed(name)) => {
					Print.clear_line!()
					Print.error_line!(View.error(LoadFailed(name)))
					$picked = True
					$next = Err(Pick)
					# The failed load changed the statuses.
					$models =
						match Server.models!(ports) {
							Ok(list) => list
							Err(err) => {
								Print.error!(View.error_for(ports.endpoint.provider, err))
								return Err(Failed)
							}
						}
				}
				Err(err) => {
					Print.clear_line!()
					return failed!(ports.endpoint.provider, err)
				}
			}
		}
	}

	## Prints the status line for each `Server.WaitEvent`.
	on_wait! : Server.WaitEvent => {}
	on_wait! = |event| Print.text!(View.wait_event(event))
}

failed! = |provider, err| {
	Print.error_line!(View.error_for(provider, err))
	Err(Failed)
}
