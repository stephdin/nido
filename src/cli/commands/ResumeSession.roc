import ../Print
import ../Resume
import ../State
import ../View
import ../../agent/Server
import ../../agent/Session
import ../../agent/Transcript
import ../../llm/Models
import ../../llm/Provider

## `/resume`: a saved session, back on its provider and model.
ResumeSession :: [].{

	## The session with this number, or one picked from the list.
	run! : State.World, State.State, Try(U64, [Unnumbered]) => State.State
	run! = |world, state, which| {
		id =
			match which {
				Ok(number) => number
				Err(Unnumbered) => {
					now_ms = (state.active.ports.clock.ms!)()
					match Resume.pick!(world.store, state.open.saved, now_ms) {
						Ok(summary) => summary.id
						Err(Cancelled) => {
							Print.block!(View.session_unchanged)
							return state
						}
						Err(Quit) => {
							Print.newline!()
							Print.block!(View.session_unchanged)
							return state
						}
						Err(Empty) | Err(Failed) => return state
					}
				}
			}
		match (world.store.load!)(id) {
			Ok(stored) => reopen!(state, stored)
			Err(Missing) => {
				Print.block!(View.session_missing(id))
				state
			}
			Err(StoreErr(message)) => {
				Print.block!(View.sessions_read_failed(message))
				state
			}
		}
	}
}

## Switch to the provider and model a loaded session was saved on. The resumed
## line names them and the destination host. If no preset has the provider's
## name, the key is missing, the server does not answer or the model is gone,
## the error goes under that line and the conversation is `Away`.
reopen! : State.State, Transcript.Stored => State.State
reopen! = |state, loaded| {
	active = state.active
	configured = state.default.configured
	conversation =
		if loaded.conversation.session_id.is_empty() {
			{ ..loaded.conversation, session_id: Session.new_session_id!(active) }
		} else {
			loaded.conversation
		}
	stored = { ..loaded, conversation }
	Print.clear!()
	Print.line!(
		View.title({
			provider: Provider.label_of(conversation.provider),
			model: conversation.model,
			folder: active.ports.project.folder,
		}),
	)
	Print.block!(
		View.resumed(
			stored.id,
			Transcript.title(conversation.messages),
			conversation.messages.len(),
		),
	)
	profile =
		match Provider.from_word(conversation.provider) {
			Ok(found) => found
			Err(Unknown) => {
				Print.block!(View.saved_provider(conversation.provider))
				return State.away(state, stored)
			}
		}
	# Named before the key is checked, so the line shows even when it is missing.
	url = Provider.url_for(profile, configured.profile, configured.url)
	Print.block!(
		View.resumed_endpoint(
			Provider.destination(profile, url),
			conversation.model,
		),
	)
	target =
		match Provider.target(configured, profile, state.env) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Print.block!(View.error(MissingKey(name)))
				return State.away(state, stored)
			}
		}
	{ ports, models } =
		match Server.reach!(active.ports, target) {
			Ok(reached) => reached
			Err(err) => {
				Print.block!(View.error_for(profile, err))
				return State.away(state, stored)
			}
		}
	model =
		match Models.find(models, conversation.model) {
			Ok(found) => found
			Err(Missing) => {
				Print.block!(View.model_gone(conversation.model))
				return State.away(state, stored)
			}
		}
	State.resumed(state, { ports, model }, stored)
}
