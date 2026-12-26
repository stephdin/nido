import ../Pick
import ../Print
import ../State
import ../views/ErrorView
import ../views/View
import ../../agent/Server
import ../../agent/Session
import ../../llm/Models
import ../../llm/Provider

## `/model`: another model of the active provider.
SwitchModel :: [].{

	## Pick, load and switch, keeping the conversation. After a failed resume it
	## moves to the model picked, even the active one.
	run! : State.World, State.State => State.State
	run! = |world, state| {
		active = state.active
		endpoint = active.ports.endpoint
		model =
			match pick!(active) {
				Ok(picked) => picked
				Err(Unchanged) => return state
			}

		here = state.open.place == Here
		if model.id == active.model.id and here {
			Print.block!(View.already_using(model.name))
			return state
		}

		# A blank line; the loading line and the result go below it.
		Print.newline!()

		match Server.select!(active.ports, model, Print.wait!) {
			Ok(new) => {
				if State.on_configured(state) {
					(world.config.model!)(new.model.id) ?? {}
				}
				Print.text!(View.active_window_title(new))
				text =
					if here {
						View.switched(new.model.name)
					} else {
						View.provider_switched(
							Provider.destination(endpoint.provider, endpoint.url),
							new.model.name,
						)
					}
				Print.line!(text)
				State.save!(world, state, State.switched(state, new))
			}
			Err(Interrupted) => {
				Print.line!(View.still_using(active.model.name))
				state
			}
			Err(err) => {
				Print.clear_line!()
				Print.error_line!(ErrorView.error_for(endpoint.provider, err))
				state
			}
		}
	}
}

## One of the active provider's models. `Unchanged`: none was picked, and the
## reason was printed.
pick! : Session.Active => Try(Models.Model, [Unchanged])
pick! = |active| {
	endpoint = active.ports.endpoint
	models =
		match Server.models!(active.ports) {
			Ok(list) => list
			Err(err) => {
				Print.error!(ErrorView.error_for(endpoint.provider, err))
				return Err(Unchanged)
			}
		}
	match Pick.model!(endpoint, models, Ok(active.model)) {
		Ok(model) => Ok(model)
		Err(Failed) => Err(Unchanged)
		Err(Cancelled) => {
			Print.block!(View.model_unchanged)
			Err(Unchanged)
		}
		# Ctrl+C or Ctrl+D leave the cursor after the prompt.
		Err(Left) => {
			Print.newline!()
			Print.block!(View.model_unchanged)
			Err(Unchanged)
		}
	}
}
