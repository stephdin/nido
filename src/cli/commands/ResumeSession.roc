import ../Input
import ../Pick
import ../Print
import ../State
import ../views/ErrorView
import ../views/ListView
import ../views/View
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
				Err(Unnumbered) =>
					match pick!(world.store, state) {
						Ok(picked) => picked
						Err(Unchanged) => return state
					}
			}
		match (world.store.load!)(id) {
			Ok(stored) => reopen!(state, stored)
			Err(Missing) => {
				Print.block!(View.session_missing(id))
				state
			}
			Err(StoreErr(message)) => {
				Print.error!(ErrorView.sessions_read_failed(message))
				state
			}
		}
	}
}

## The saved sessions, then the number of one at a `sessions › ` prompt.
## `Unchanged`: none was picked, and the reason was printed.
pick! : Transcript.Store, State.State => Try(U64, [Unchanged])
pick! = |store, state| {
	summaries =
		match (store.recent!)(limit) {
			Ok(list) => list
			Err(StoreErr(message)) => {
				Print.error!(ErrorView.sessions_read_failed(message))
				return Err(Unchanged)
			}
		}
	now_ms = (state.active.ports.clock.ms!)()
	Print.block!(ListView.sessions(summaries, state.open.saved, now_ms))
	if summaries.is_empty() {
		return Err(Unchanged)
	}

	Print.line!(ListView.sessions_hint)
	match Pick.ask!(ListView.sessions_prompt, |line| listed(summaries, line)) {
		Chosen(id) => Ok(id)
		Empty => {
			Print.block!(View.session_unchanged)
			Err(Unchanged)
		}
		Left => {
			Print.newline!()
			Print.block!(View.session_unchanged)
			Err(Unchanged)
		}
	}
}

## How many sessions the list shows.
limit : U64
limit = 10

## The session number typed, if the list shows it. They are not counted from 1.
listed : List(Transcript.Summary), Str -> [Chosen(U64), Empty, Invalid]
listed = |summaries, line|
	match Input.session_id(line) {
		Id(id) => if (summaries.any(|summary| summary.id == id)) Chosen(id) else Invalid
		Empty => Empty
		Invalid => Invalid
	}

## Switch to the provider and model a loaded session was saved on. When they
## can't be reached, the error goes under the resumed line and the conversation is
## `Away`.
reopen! : State.State, Transcript.Stored => State.State
reopen! = |state, loaded| {
	conversation =
		if loaded.conversation.session_id.is_empty() {
			{ ..loaded.conversation, session_id: Session.new_session_id!(state.active) }
		} else {
			loaded.conversation
		}
	stored = { ..loaded, conversation }
	Print.clear!()
	Print.line!(
		View.title({
			provider: Provider.label_of(conversation.provider),
			model: conversation.model,
			folder: state.active.ports.project.folder,
		}),
	)
	Print.block!(
		View.resumed(
			stored.id,
			Transcript.title(conversation.messages),
			conversation.messages.len(),
		),
	)
	match return_to!(state, conversation) {
		Ok(active) => State.resumed(state, active, stored)
		Err(Printed) => State.away(state, stored)
	}
}

## The provider and model a conversation was saved on, asked once; names the
## destination host. `Printed`: no preset has the provider's name, the key is
## missing, the server does not answer or the model is gone.
return_to! : State.State, Session.Conversation => Try(Session.Active, [Printed])
return_to! = |state, conversation| {
	configured = state.default.configured
	profile =
		match Provider.from_word(conversation.provider) {
			Ok(found) => found
			Err(Unknown) => return failed!(ErrorView.saved_provider(conversation.provider))
		}
	# Named before the key is checked, so the line shows even when it is missing.
	url = Provider.url_for(profile, configured.profile, configured.url)
	Print.block!(
		View.resumed_endpoint(Provider.destination(profile, url), conversation.model),
	)
	target =
		match Provider.target(configured, profile, state.env) {
			Ok(found) => found
			Err(MissingKey(name)) => return failed!(ErrorView.error(MissingKey(name)))
		}
	{ ports, models } =
		match Server.reach!(state.active.ports, target) {
			Ok(reached) => reached
			Err(err) => return failed!(ErrorView.error_for(profile, err))
		}
	match Models.find(models, conversation.model) {
		Ok(model) => Ok({ ports, model })
		Err(Missing) => failed!(ErrorView.model_gone(conversation.model))
	}
}

failed! : Str => Try(_, [Printed])
failed! = |error| {
	Print.error!(error)
	Err(Printed)
}

# Tests

summary : U64 -> Transcript.Summary
summary = |id| { id, title: "Hello", updated_ms: 0, messages: 3, model: "a" }

expect listed([summary(7), summary(3)], " 3 ") == Chosen(3)

expect listed([summary(7), summary(3)], "1") == Invalid

expect listed([summary(7)], "x") == Invalid

expect listed([summary(7)], "") == Empty
