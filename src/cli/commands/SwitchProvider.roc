import ./ConfigureSetup
import ../Pick
import ../Print
import ../State
import ../views/ErrorView
import ../views/ListView
import ../views/View
import ../../agent/Server
import ../../agent/Session
import ../../llm/Models
import ../../llm/Provider

## `/provider`: another provider and a model there.
SwitchProvider :: [].{

	## The configured provider keeps its URL and key variable; another preset takes
	## its built-in URL and default variable. Applies and saves only after a model
	## is chosen; else the state stays and the reason was printed.
	run! : State.World, State.State => State.State
	run! = |world, state| {
		Print.newline!()
		Print.line!(View.provider_title)
		match choose!(state) {
			Ok(choice) => switch!(world, state, choice)
			Err(Unchanged) | Err(Failed) => state
			Err(Cancelled) => {
				Print.newline!()
				Print.block!(View.provider_unchanged)
				state
			}
		}
	}
}

## A provider that answered, and the model picked there.
Choice : {
	keyed : ConfigureSetup.Keyed,
	ports : Session.Ports,
	model : Models.Model,
}

## Pick a preset, ask for a key the env lacks, then pick a model there. The active
## provider is only picked again when the conversation is `Away` (a failed resume).
## `Unchanged`: it is active already. `Failed`: the error was printed.
choose! : State.State => Try(Choice, [Cancelled, Unchanged, Failed])
choose! = |state| {
	current = state.active.ports
	provider =
		Pick.option!(ListView.provider_options, current.endpoint.provider, ListView.setup_prompt)?
	if provider.name == current.endpoint.provider.name and state.open.place == Here {
		Print.block!(View.already_using(provider.label))
		return Err(Unchanged)
	}
	keyed = ConfigureSetup.key!(state.default.configured, provider, state.env)?
	{ ports, models } =
		match Server.reach!(current, keyed.target) {
			Ok(reached) => reached
			Err(err) => {
				Print.error!(ErrorView.error_for(provider, err))
				return Err(Failed)
			}
		}
	match Pick.model!(ports.endpoint, models, Err(None)) {
		Ok(model) => Ok({ keyed, ports, model })
		Err(Failed) => Err(Failed)
		Err(Cancelled) | Err(Left) => Err(Cancelled)
	}
}

## Load the model, then save the choice and move the conversation there.
switch! : State.World, State.State, Choice => State.State
switch! = |world, state, { keyed, ports, model }| {
	{ profile, url, .. } = keyed.target
	# A blank line; the loading line and the result go below it.
	Print.newline!()
	match Server.select!(ports, model, Print.wait!) {
		Ok(active) => {
			chosen = { provider: profile.name, url, model: active.model.id }
			match (world.config.provider!)(chosen) {
				Ok({}) => {}
				Err(SaveFailed(msg)) => Print.error!(ErrorView.error(SaveFailed(msg)))
			}
			env = ConfigureSetup.save_key!(world.env, keyed.pending_key, keyed.env)
			Print.line!(
				View.provider_switched(Provider.destination(profile, url), active.model.name),
			)
			Print.text!(View.active_window_title(active))
			moved = State.moved(state, { active, env, api_key_env: keyed.api_key_env })
			State.save!(world, state, moved)
		}
		Err(Interrupted) => {
			Print.line!(View.still_using(state.active.model.name))
			state
		}
		Err(err) => {
			Print.clear_line!()
			Print.error_line!(ErrorView.error_for(profile, err))
			state
		}
	}
}
