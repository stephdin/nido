import pf.Signal
import ./ChatView
import ./Input
import ./Picker
import ./Print
import ./Read
import ./Resume
import ./Setup
import ./Start
import ./State
import ./View
import ../agent/Server
import ../agent/Session
import ../agent/Tools
import ../agent/Transcript
import ../llm/Models
import ../llm/Provider

## The `› ` loop: read a line, run a command or ask the model. A command takes
## the state and returns the next one, or the same when nothing changed.
Repl :: [].{

	## Start-up, then the loop until `/exit`, Ctrl+D or Ctrl+C.
	run! : State.World, Setup.Ready, Start.Options => Try({}, _)
	run! = |world, given, options| {
		started =
			match Start.run!(world, given, options) {
				Ok(first) => first
				# Ctrl+C or Ctrl+D: leave quietly, on a new line.
				Err(Quit) => {
					Print.newline!()
					return Ok({})
				}
				Err(Failed) => return Err(Exit(1))
			}
		var $state = started
		while True {
			# A Ctrl+C left pending would interrupt the next read too.
			_ = Signal.poll!()
			line =
				match Read.line!(View.prompt) {
					Typed(typed) => typed
					Garbled => ""
					# Ctrl+C or Ctrl+D: leave quietly, on a new line.
					Interrupted | Closed => {
						Print.newline!()
						break
					}
				}
			$state =
				match Input.command(line) {
					Empty => $state
					Quit => break
					Help => show!(View.help, $state)
					New => new!($state)
					Model => switch!(world, $state)
					Provider => Setup.provider!(world, $state)
					Setup => Setup.change!(world, $state)
					Tools => Setup.tools!(world, $state)
					Context => show!(context_of($state.open.conversation), $state)
					Resume(which) => resume!(world, $state, which)
					Unknown(command) => show!(View.unknown_command(command), $state)
					Message(prompt) => ask!(world, $state, prompt)
				}
		}
		Ok({})
	}
}

## Print the block, keep the state.
show! : Str, State.State => State.State
show! = |text, state| {
	Print.block!(text)
	state
}

## `/context`: what the model is given.
context_of : Session.Conversation -> Str
context_of = |{ messages, permissions, .. }|
	View.context({
		prompt: Session.prompt_text(messages) ?? "",
		tools: Tools.offered(permissions).map(|tool| tool.name),
		messages,
	})

## `/new`: a fresh conversation on the configured default. Unless that is active
## already, connect there once without waiting, then pick or load its preferred
## model. When it can't be reached, the error is printed and the conversation
## stays. `nido.conf` is not rewritten.
new! : State.State => State.State
new! = |state| {
	active = state.active
	if State.on_default(state) {
		return begin_on!(state, active)
	}

	configured = state.default.configured
	target =
		match Provider.target(configured, configured.profile, state.env) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Print.block!(View.error(MissingKey(name)))
				Print.block!(View.configured_unreachable)
				return state
			}
		}
	{ ports, models } =
		match Server.reach!(active.ports, target) {
			Ok(reached) => reached
			Err(err) => {
				Print.block!(View.error_for(target.profile, err))
				Print.block!(View.configured_unreachable)
				return state
			}
		}
	model =
		match Server.start(models, state.default.preferred) {
			Ok(found) => found
			Err(Pick) =>
				match Picker.pick!(ports.endpoint, models, Err(None)) {
					Ok(found) => found
					Err(_) => return state
				}
		}
	match Server.select!(ports, model, Print.wait!) {
		Ok(selected) => begin_on!(state, selected)
		Err(Interrupted) => {
			Print.line!(View.still_using(active.model.name))
			state
		}
		Err(err) => {
			Print.clear_line!()
			Print.error_line!(View.error_for(target.profile, err))
			state
		}
	}
}

begin_on! : State.State, Session.Active => State.State
begin_on! = |state, active| {
	conversation = Session.new_conversation!(active, state.open.conversation.permissions)
	next = State.renewed(state, active, conversation)
	Print.clear!()
	Start.greet!(next)
	next
}

## `/model`: pick, load and switch inside the active provider, keeping the
## conversation. After a failed resume it moves to the model picked, even the
## active one.
switch! : State.World, State.State => State.State
switch! = |world, state| {
	active = state.active
	endpoint = active.ports.endpoint
	models =
		match Server.models!(active.ports) {
			Ok(list) => list
			Err(err) => {
				Print.error!(View.error_for(endpoint.provider, err))
				return state
			}
		}
	model =
		match Picker.pick!(endpoint, models, Ok(active.model)) {
			Ok(m) => m
			Err(Failed) => return state
			Err(Cancelled) => {
				Print.block!(View.model_unchanged)
				return state
			}
			# Ctrl+C or Ctrl+D leave the cursor after the prompt.
			Err(Quit) => {
				Print.newline!()
				Print.block!(View.model_unchanged)
				return state
			}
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
						Provider.destination(new.ports.endpoint.provider, new.ports.endpoint.url),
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
			Print.error_line!(View.error_for(endpoint.provider, err))
			state
		}
	}
}

## `/resume`: the session with this number, or one picked from the list.
resume! : State.World, State.State, Try(U64, [Unnumbered]) => State.State
resume! = |world, state, which| {
	id =
		match which {
			Ok(number) => number
			Err(Unnumbered) => {
				now_ms = (state.active.ports.clock.ms!)()
				match Resume.pick!(world.store, state.open.saved, now_ms) {
					Ok(summary) => summary.id
					Err(Cancelled) => return show!(View.session_unchanged, state)
					Err(Quit) => {
						Print.newline!()
						return show!(View.session_unchanged, state)
					}
					Err(Empty) | Err(Failed) => return state
				}
			}
		}
	match (world.store.load!)(id) {
		Ok(stored) => reopen!(state, stored)
		Err(Missing) => show!(View.session_missing(id), state)
		Err(StoreErr(message)) => show!(View.sessions_read_failed(message), state)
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

## A turn, unless the conversation is `Away`. A failed request keeps the old
## conversation.
ask! : State.World, State.State, Str => State.State
ask! = |world, state, prompt| {
	{ active, open, display, .. } = state
	{ provider, model, .. } = open.conversation
	if open.place == Away {
		return show!(View.not_here(Provider.label_of(provider), model), state)
	}

	print! = |event| Print.text!(ChatView.event(display.thinking, event))
	match Session.ask!(active, open.conversation, prompt, print!) {
		Ok({ conversation: next, ending, usage }) => {
			match ending {
				Answered => {}
				GaveUp => Print.error!(ChatView.stopped)
				Interrupted => Print.block!(ChatView.interrupted)
			}
			if display.statistics {
				Print.text!(ChatView.usage(usage, active.model.context_size))
			}
			State.save!(world, state, State.answered(state, next))
		}
		Err(err) => {
			Print.error!(View.error(err))
			state
		}
	}
}
