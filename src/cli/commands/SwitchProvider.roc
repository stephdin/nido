import ./ConfigureSetup
import ../Pick
import ../Picker
import ../Print
import ../State
import ../View
import ../../agent/Server
import ../../config/Env
import ../../llm/Provider

## `/provider`: another provider and a model there.
SwitchProvider :: [].{

	## Pick a preset, ask for a key the env lacks, then pick a model there and
	## load it. The configured provider keeps its URL and key variable; another
	## preset takes its built-in URL and default variable.
	## The active provider is only picked again when the conversation is `Away`
	## (a failed resume). Applies and saves only after a model is chosen; else
	## the state stays and the reason was printed.
	run! : State.World, State.State => State.State
	run! = |world, state| {
		active = state.active
		configured = state.default.configured
		Print.newline!()
		Print.line!(View.provider_title)
		chosen =
			match Pick.option!(
				View.provider_options,
				active.ports.endpoint.provider,
				View.setup_prompt,
			) {
				Ok(p) => p
				Err(Cancelled) => {
					Print.newline!()
					Print.block!(View.provider_unchanged)
					return state
				}
			}
		if chosen.name == active.ports.endpoint.provider.name and state.open.place == Here {
			Print.block!(View.already_using(chosen.label))
			return state
		}
		override = Provider.override_for(configured, chosen)
		var $vars = state.env
		var $pending = Err(None)
		match Provider.key_needed(chosen, override, $vars) {
			Needed(name) => {
				key =
					match ConfigureSetup.prompt_key!(chosen, name) {
						Ok(found) => found
						Err(Cancelled) => {
							Print.newline!()
							Print.block!(View.provider_unchanged)
							return state
						}
					}
				$vars = Env.put($vars, name, key)
				$pending = Ok({ name, value: key })
			}
			Settled => {}
		}
		target =
			match Provider.target(configured, chosen, $vars) {
				Ok(found) => found
				Err(MissingKey(name)) => {
					Print.block!(View.error(MissingKey(name)))
					return state
				}
			}
		{ ports, models } =
			match Server.reach!(active.ports, target) {
				Ok(reached) => reached
				Err(err) => {
					Print.error!(View.error_for(chosen, err))
					return state
				}
			}
		model =
			match Picker.pick!(ports.endpoint, models, Err(None)) {
				Ok(m) => m
				Err(Failed) => return state
				Err(Cancelled) | Err(Quit) => {
					Print.newline!()
					Print.block!(View.provider_unchanged)
					return state
				}
			}
		# A blank line; the loading line and the result go below it.
		Print.newline!()
		match Server.select!(ports, model, Print.wait!) {
			Ok(selected) => {
				saved =
					(world.config.provider!)({
						provider: chosen.name,
						url: target.url,
						model: selected.model.id,
					})
				match saved {
					Ok({}) => {}
					Err(SaveFailed(msg)) => {
						Print.error!(View.error(SaveFailed(msg)))
					}
				}
				saved_env = ConfigureSetup.save_key!(world.env, $pending, $vars)
				Print.line!(
					View.provider_switched(
						Provider.destination(chosen, target.url),
						selected.model.name,
					),
				)
				Print.text!(View.active_window_title(selected))

				moved = State.moved(
					state,
					{ active: selected, env: saved_env, api_key_env: override },
				)
				State.save!(world, state, moved)
			}
			Err(Interrupted) => {
				Print.line!(View.still_using(active.model.name))
				state
			}
			Err(err) => {
				Print.clear_line!()
				Print.error_line!(View.error_for(chosen, err))
				state
			}
		}
	}
}
