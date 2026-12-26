import ../Pick
import ../Print
import ../Start
import ../State
import ../views/ErrorView
import ../views/View
import ../../agent/Server
import ../../agent/Session
import ../../llm/Provider

## `/new`: a fresh conversation on the configured default.
StartSession :: [].{

	## Unless the default is active already, connect there once without waiting,
	## then pick or load its preferred model. When it can't be reached, the error
	## is printed and the conversation stays. `nido.conf` is not rewritten.
	run! : State.State => State.State
	run! = |state| {
		active = state.active
		if State.on_default(state) {
			return begin!(state, active)
		}

		configured = state.default.configured
		target =
			match Provider.target(configured, configured.profile, state.env) {
				Ok(found) => found
				Err(MissingKey(name)) => {
					Print.error!(ErrorView.error(MissingKey(name)))
					Print.error!(ErrorView.configured_unreachable)
					return state
				}
			}
		{ ports, models } =
			match Server.reach!(active.ports, target) {
				Ok(reached) => reached
				Err(err) => {
					Print.error!(ErrorView.error_for(target.profile, err))
					Print.error!(ErrorView.configured_unreachable)
					return state
				}
			}
		model =
			match Server.start(models, state.default.preferred) {
				Ok(found) => found
				Err(Pick) =>
					match Pick.model!(ports.endpoint, models, Err(None)) {
						Ok(found) => found
						Err(_) => return state
					}
			}
		match Server.select!(ports, model, Print.wait!) {
			Ok(selected) => begin!(state, selected)
			Err(Interrupted) => {
				Print.line!(View.still_using(active.model.name))
				state
			}
			Err(err) => {
				Print.clear_line!()
				Print.error_line!(ErrorView.error_for(target.profile, err))
				state
			}
		}
	}
}

## A new conversation on `active`, on a clean screen.
begin! : State.State, Session.Active => State.State
begin! = |state, active| {
	conversation = Session.new_conversation!(active, state.open.conversation.permissions)
	next = State.renewed(state, active, conversation)
	Print.clear!()
	Start.greet!(next)
	next
}
