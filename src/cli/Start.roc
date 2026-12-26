import ./Pick
import ./Print
import ./State
import ./commands/ConfigureSetup
import ./views/ErrorView
import ./views/Style
import ./views/View
import ../agent/Server
import ../agent/Session
import ../config/Config
import ../llm/Models

## From launch to the first prompt: the setup if needed, the server, the model,
## the title.
Start :: [].{

	## What else `main` read. `fresh`: there is no `nido.conf` yet, so the setup
	## runs first. `store_problem` is why sessions are off, if they are.
	Options : {
		preferred : Try(Str, [Unset]),
		permissions : Session.Permissions,
		fresh : Bool,
		store_problem : Try(Str, [None]),
	}

	## The first state. Ctrl+C while waiting for the server opens the setup and
	## tries again. `Quit` is Ctrl+C or Ctrl+D elsewhere; `Failed`: the error is
	## printed.
	run! : State.World, ConfigureSetup.Ready, Options => Try(State.State, [Quit, Failed])
	run! = |world, given, { preferred, permissions, fresh, store_problem }| {
		var $ready = if (fresh) ConfigureSetup.first!(world, given)? else given
		while True {
			match connect!($ready.ports, world.config, preferred) {
				Ok(active) => {
					state = State.started({
						active,
						conversation: Session.new_conversation!(active, permissions),
						display: $ready.display,
						env: $ready.env,
						api_key_env: $ready.api_key_env,
						store_warned: store_problem.is_ok(),
					})
					greet!(state)
					match store_problem {
						Ok(reason) => Print.error!(ErrorView.sessions_off(reason))
						Err(None) => {}
					}
					return Ok(state)
				}
				Err(Quit) => return Err(Quit)
				Err(Failed) => return Err(Failed)
				Err(Settings) => {
					$ready = ConfigureSetup.first!(world, $ready)?
				}
			}
		}
	}

	## The title of a new conversation, and a dim warning when `AGENTS.md` was cut.
	greet! : State.State => {}
	greet! = |{ active, open, .. }| {
		Print.line!(View.active_title(active))
		warning = View.instructions_cut(open.conversation.instructions)
		if !warning.is_empty() {
			Print.block!(warning)
		}
	}
}

## The endpoint and model to start on.
Connected : Try(Session.Active, [Quit, Failed, Settings])

## Wait for the server, then load the preferred model or let the user pick one.
## Errors are printed here. `Settings` is Ctrl+C on the server wait.
connect! : Session.Ports, Config.Save, Try(Str, [Unset]) => Connected
connect! = |ports, save, preferred| {
	Print.text!(View.connecting(ports.endpoint.url))
	models =
		match Server.connect!(ports, Print.wait!) {
			Ok(list) => list
			Err(Interrupted) => {
				Print.clear_line!()
				return Err(Settings)
			}
			Err(err) => {
				Print.line!(Style.nido)
				return failed!(ports.endpoint.provider, err)
			}
		}

	load!(ports, save, models, preferred)
}

## Load the preferred model, or the one the user picks; after a failed load, they
## pick again.
load! : Session.Ports, Config.Save, List(Models.Model), Try(Str, [Unset]) => Connected
load! = |ports, save, models, preferred| {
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
						Print.text!(Style.nido)
					}
					$picked = True
					pick!(ports, $models)?
				}
			}

		match Server.select!(ports, model, Print.wait!) {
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
				Print.error_line!(ErrorView.error(LoadFailed(name)))
				$picked = True
				$next = Err(Pick)
				# The failed load changed the statuses.
				$models =
					match Server.models!(ports) {
						Ok(list) => list
						Err(err) => {
							Print.error!(ErrorView.error_for(ports.endpoint.provider, err))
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

pick! = |ports, models|
	match Pick.model!(ports.endpoint, models, Err(None)) {
		Ok(model) => Ok(model)
		Err(Failed) => Err(Failed)
		Err(Left) | Err(Cancelled) => Err(Quit)
	}

failed! = |provider, err| {
	Print.error_line!(ErrorView.error_for(provider, err))
	Err(Failed)
}
