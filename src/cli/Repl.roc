import pf.Signal
import ./ChatView
import ./Input
import ./Picker
import ./Print
import ./Read
import ./Resume
import ./Setup
import ./Start
import ./View
import ../agent/Server
import ../agent/Session
import ../agent/Tools
import ../agent/Transcript
import ../config/Config
import ../config/Env
import ../llm/Models
import ../llm/Provider

## The `› ` loop: read a line, run a command or ask the model.
Repl :: [].{

	## What `nido.conf` and `.env` said before setup. `fresh`: there is no
	## `nido.conf` yet, so the setup runs first.
	Options : {
		preferred : Try(Str, [Unset]),
		api_key_env : Config.KeyEnv,
		env : Env.Map,
		display : Config.Display,
		permissions : Session.Permissions,
		fresh : Bool,
	}

	## The configured default in `nido.conf`: the provider, URL and key override
	## there, and its preferred model. `/new` goes back to it; `/provider`,
	## `/model` and `/setup` keep it level with the file, `/resume` leaves it
	## alone.
	Default : {
		configured : Provider.Configured,
		preferred : Try(Str, [Unset]),
	}

	## What a loaded session gives: its id, the active endpoint it runs on, the
	## conversation and whether a turn may be sent (False after a failed check).
	Resumed : {
		id : U64,
		active : Session.Active,
		conversation : Session.Conversation,
		ready : Bool,
	}

	## The setup if needed, start-up, then the loop until `/exit`, Ctrl+D or Ctrl+C.
	run! : Session.Ports, Setup.Save, Transcript.Store, Try(Str, [None]), Options => Try({}, _)
	run! = |given, writes, store, store_problem, options| {
		ready =
			if options.fresh {
				Setup.first!(given, writes, options.env, options.api_key_env, options.display)
			} else {
				Ok({
					ports: given,
					display: options.display,
					env: options.env,
					api_key_env: options.api_key_env,
				})
			}
		{ ports, display, env, api_key_env } = match ready {
			Ok(r) => r
			Err(Quit) => {
				Print.newline!()
				return Ok({})
			}
		}
		state = { display, env, api_key_env }
		started = match start!(ports, writes, state, options.preferred) {
			Ok(ok) => ok
			# Ctrl+C or Ctrl+D: leave quietly, on a new line.
			Err(Quit) => {
				Print.newline!()
				return Ok({})
			}
			Err(Failed) => return Err(Exit(1))
		}
		var $display = started.state.display
		var $env = started.state.env
		var $api_key_env = started.state.api_key_env
		var $active = started.active
		var $default = default_of($active, $api_key_env)

		folder = $active.ports.project.folder
		Print.line!(title_of($active, folder))

		var $conversation = Session.new_conversation!($active, options.permissions)
		var $session = Err(Unsaved)
		var $ready = True
		var $store_warned = store_problem.is_ok()
		warn_cut!($conversation.instructions)
		warn_store!(store_problem)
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
			match Input.command(line) {
				Empty => {}
				Quit => break
				Help => Print.block!(View.help)
				Model => {
					here = same_place($ready, $active, $conversation)
					switched = switch!($active, $conversation, here, writes.config, folder)
					if switched.changed {
						$active = switched.active
						$conversation = switched.conversation
						$ready = True
						$default = { ..$default, preferred: Ok($active.model.id) }
						saved = persist!(
							$active,
							store,
							$session,
							$conversation,
							$store_warned,
						)
						$session = saved.session
						$store_warned = saved.warned
					}
				}
				Provider => {
					here = same_place($ready, $active, $conversation)
					match Setup.provider!($active, here, writes, $env, $default.configured) {
						Ok(switched) => {
							$active = switched.active
							$env = switched.env
							$api_key_env = switched.api_key_env
							$default = default_of($active, $api_key_env)
							$conversation = Session.following($active, $conversation)
							$ready = True
							Print.text!(window_title_of($active, folder))
							saved = persist!(
								$active,
								store,
								$session,
								$conversation,
								$store_warned,
							)
							$session = saved.session
							$store_warned = saved.warned
						}
						Err(Unchanged) => {}
					}
				}
				Setup => {
					match Setup.change!({
						active: $active,
						writes,
						env: $env,
						display: $display,
						configured: $default.configured,
					}) {
						Ok(changed) => {
							moved = endpoint_changed($active, changed.active)
							$active = changed.active
							$display = changed.display
							$env = changed.env
							$api_key_env = changed.api_key_env
							$default = default_of($active, $api_key_env)
							if moved {
								$conversation = Session.following($active, $conversation)
								$ready = True
								Print.text!(window_title_of($active, folder))
								saved = persist!(
									$active,
									store,
									$session,
									$conversation,
									$store_warned,
								)
								$session = saved.session
								$store_warned = saved.warned
							} else if changed.listed and same_place(True, $active, $conversation) {
								# The server answered, so a failed resume on it is over.
								$ready = True
							}
						}
						Err(Cancelled) => {}
					}
				}
				New => {
					match new_session!($active, $default, $env) {
						Ok(next) => {
							$active = next
							$conversation = Session.new_conversation!(
								$active,
								$conversation.permissions,
							)
							$session = Err(Unsaved)
							$ready = True
							Print.clear!()
							Print.line!(title_of($active, folder))
							warn_cut!($conversation.instructions)
						}
						Err(None) => {}
					}
				}
				Tools => {
					match Setup.tools!(writes.config, $conversation.permissions) {
						Ok(p) => {
							$conversation = Session.with_permissions($active, $conversation, p)
							saved = persist!(
								$active,
								store,
								$session,
								$conversation,
								$store_warned,
							)
							$session = saved.session
							$store_warned = saved.warned
						}
						Err(Cancelled) => {}
					}
				}
				Context => {
					prompt = Session.prompt_text($conversation.messages) ?? ""
					tools = Tools.offered($conversation.permissions).map(|tool| tool.name)
					Print.block!(
						View.context({
							prompt,
							tools,
							messages: $conversation.messages,
						}),
					)
				}
				Resume(Ok(id)) => {
					match resume!($active, store, id, $conversation.permissions, $env, $default) {
						Ok(resumed) => {
							$active = resumed.active
							$conversation = resumed.conversation
							$session = Ok(resumed.id)
							$ready = resumed.ready
						}
						Err(Unchanged) => {}
					}
				}
				Resume(Err(Unnumbered)) => {
					now_ms = ($active.ports.clock.ms!)()
					match Resume.pick!(store, $session, now_ms) {
						Ok(summary) =>
							match resume!(
								$active,
								store,
								summary.id,
								$conversation.permissions,
								$env,
								$default,
							) {
								Ok(resumed) => {
									$active = resumed.active
									$conversation = resumed.conversation
									$session = Ok(resumed.id)
									$ready = resumed.ready
								}
								Err(Unchanged) => {}
							}
						Err(Cancelled) => Print.block!(View.session_unchanged)
						Err(Empty) => {}
						Err(Quit) => {
							Print.newline!()
							Print.block!(View.session_unchanged)
						}
						Err(Failed) => {}
					}
				}
				Unknown(command) => Print.block!(View.unknown_command(command))
				Message(prompt) => {
					if same_place($ready, $active, $conversation) {
						result = ask!($active, $display, $conversation, prompt)
						$conversation = result.conversation
						if result.changed {
							saved = save_and_track!(
								$active,
								store,
								$session,
								$conversation,
								$store_warned,
							)
							$session = saved.session
							$store_warned = saved.warned
						}
					} else {
						Print.block!(
							View.not_here(
								Provider.label_of($conversation.provider),
								$conversation.model,
							),
						)
					}
				}
			}
		}
		Ok({})
	}

	## What setup can change while start-up retries.
	State : {
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## The active session and the state it started with.
	Started : {
		active : Session.Active,
		state : State,
	}

	## Start-up; Ctrl+C while waiting for the server opens setup and tries again.
	start! : Session.Ports, Setup.Save, State, Try(Str, [Unset]) => Try(Started, [Quit, Failed])
	start! = |ports, writes, state, preferred| {
		var $ports = ports
		var $state = state
		while True {
			match Start.run!($ports, writes.config, preferred) {
				Ok(active) => return Ok({ active, state: $state })
				Err(Quit) => return Err(Quit)
				Err(Failed) => return Err(Failed)
				Err(Settings) => {
					ready =
						match Setup.first!(
							$ports,
							writes,
							$state.env,
							$state.api_key_env,
							$state.display,
						) {
							Ok(r) => r
							Err(Quit) => return Err(Quit)
						}
					$ports = ready.ports
					$state = {
						display: ready.display,
						env: ready.env,
						api_key_env: ready.api_key_env,
					}
				}
			}
		}
	}
}

## Whether a switch moved the conversation to another provider, URL or model:
## the provider, URL and model of the endpoint before and after.
endpoint_changed = |before, after|
	on_pair(
		before.ports.endpoint.provider.name,
		before.ports.endpoint.url,
		before.model.id,
		after.ports.endpoint.provider.name,
		after.ports.endpoint.url,
		after.model.id,
	)

on_pair = |provider, url, model, next_provider, next_url, next_model|
	provider != next_provider or url != next_url or model != next_model

## Whether a turn in `conversation` goes to the active endpoint (`provider` and
## `model`). A resume that could not reach its provider leaves them apart, and
## nothing is sent until the user switches.
on_endpoint : Str, Str, Session.Conversation -> Bool
on_endpoint = |provider, model, conversation|
	conversation.provider == provider and conversation.model == model

## Whether the conversation can be sent as things are: its last resume reached
## the provider (`ready`) and it is on the active endpoint. When it is not,
## picking the active provider or model again connects instead of doing nothing.
same_place : Bool, Session.Active, Session.Conversation -> Bool
same_place = |ready, active, conversation|
	is_here(ready, active.ports.endpoint.provider.name, active.model.id, conversation)

is_here : Bool, Str, Str, Session.Conversation -> Bool
is_here = |ready, provider, model, conversation|
	ready and on_endpoint(provider, model, conversation)

## The configured default that matches what is active now.
default_of : Session.Active, Config.KeyEnv -> Repl.Default
default_of = |active, api_key_env| {
	{
		configured: {
			profile: active.ports.endpoint.provider,
			url: active.ports.endpoint.url,
			override: api_key_env,
		},
		preferred: Ok(active.model.id),
	}
}

## `/new`: the active endpoint to start a fresh conversation on. The configured
## default when it is already active; otherwise it connects there once without
## waiting, picks or loads its preferred model and returns the active endpoint.
## `Err(None)`: it could not be reached; the error is printed, the current
## endpoint stays and `nido.conf` is not rewritten.
new_session! = |active, default, env| {
	same =
		active.ports.endpoint.provider.name == default.configured.profile.name
			and active.ports.endpoint.url == default.configured.url
			and default.preferred == Ok(active.model.id)
	if same {
		return Ok(active)
	}
	target =
		match Provider.target(default.configured, default.configured.profile, env) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Print.block!(View.error(MissingKey(name)))
				Print.block!(View.configured_unreachable)
				return Err(None)
			}
		}
	{ ports, models } =
		match Server.reach!(active.ports, target) {
			Ok(reached) => reached
			Err(err) => {
				Print.block!(View.error_for(target.profile, err))
				Print.block!(View.configured_unreachable)
				return Err(None)
			}
		}
	model =
		match Server.start(models, default.preferred) {
			Ok(found) => found
			Err(Pick) =>
				match Picker.pick!(ports.endpoint, models, Err(None)) {
					Ok(found) => found
					Err(_) => return Err(None)
				}
		}
	match Server.select!(ports, model, Start.on_wait!) {
		Ok(selected) => Ok(selected)
		Err(Interrupted) => {
			Print.line!(View.still_using(active.model.name))
			Err(None)
		}
		Err(err) => {
			Print.clear_line!()
			Print.error_line!(View.error_for(target.profile, err))
			Err(None)
		}
	}
}

## The dim warning after the title when `sessions.db` cannot be used.
warn_store! = |problem| {
	match problem {
		Ok(reason) => Print.block!(View.sessions_off(reason))
		Err(None) => {}
	}
}

## Save the conversation when it is already saved, so the stored row follows the
## provider and model it now uses; an unsaved one writes nothing yet.
persist! = |active, store, session, conversation, warned| {
	match session {
		Ok(_) => save_and_track!(active, store, session, conversation, warned)
		Err(Unsaved) => { session, warned }
	}
}

## Save the conversation; a failure prints one warning and keeps the old id.
save_and_track! = |active, store, session, conversation, warned| {
	match save_session!(active, store, session, conversation) {
		Ok(id) => { session: Ok(id), warned }
		Err(StoreErr(message)) => {
			if !warned {
				Print.block!(View.sessions_save_failed(message))
			}
			{ session, warned: True }
		}
	}
}

## The store call for one save: the folder comes from `active`, the provider and
## model from the conversation itself.
save_session! = |active, store, session, conversation| {
	now_ms = (active.ports.clock.ms!)()
	(store.save!)({
		id: session,
		conversation,
		folder: active.ports.project.folder,
		now_ms,
	})
}

## Load a session and switch to the provider and model it was saved on. The
## resumed line names them and the destination host. If the provider no preset
## names, the key is missing, the server does not answer or the model is gone,
## the error goes under that line, the conversation stays loaded on its saved
## pair, and nothing is sent until the user switches explicitly. `Unchanged`: it
## was missing or could not be read, and the note is printed.
resume! = |active, store, id, permissions, env, default| {
	loaded =
		match (store.load!)(id) {
			Ok(stored) => stored
			Err(Missing) => {
				Print.block!(View.session_missing(id))
				return Err(Unchanged)
			}
			Err(StoreErr(message)) => {
				Print.block!(View.sessions_read_failed(message))
				return Err(Unchanged)
			}
		}
	saved = loaded.conversation
	conversation =
		if saved.session_id.is_empty() {
			{ ..saved, session_id: Session.new_session_id!(active) }
		} else {
			saved
		}
	folder = active.ports.project.folder
	Print.clear!()
	Print.line!(
		View.title({
			provider: Provider.label_of(conversation.provider),
			model: conversation.model,
			folder,
		}),
	)
	Print.block!(
		View.resumed(
			loaded.id,
			Transcript.title(conversation.messages),
			conversation.messages.len(),
		),
	)
	profile =
		match Provider.from_word(conversation.provider) {
			Ok(found) => found
			Err(Unknown) => {
				Print.block!(View.saved_provider(conversation.provider))
				return Ok(kept(active, loaded.id, conversation, permissions))
			}
		}
	# Named before the key is checked, so the line shows even when it is missing.
	url = Provider.url_for(profile, default.configured.profile, default.configured.url)
	Print.block!(
		View.resumed_endpoint(
			Provider.destination(profile, url),
			conversation.model,
		),
	)
	target =
		match Provider.target(default.configured, profile, env) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Print.block!(View.error(MissingKey(name)))
				return Ok(kept(active, loaded.id, conversation, permissions))
			}
		}
	{ ports, models } =
		match Server.reach!(active.ports, target) {
			Ok(reached) => reached
			Err(err) => {
				Print.block!(View.error_for(profile, err))
				return Ok(kept(active, loaded.id, conversation, permissions))
			}
		}
	model =
		match Models.find(models, conversation.model) {
			Ok(found) => found
			Err(Missing) => {
				Print.block!(View.model_gone(conversation.model))
				return Ok(kept(active, loaded.id, conversation, permissions))
			}
		}
	moved = { ports, model }
	next =
		if conversation.permissions == permissions {
			conversation
		} else {
			Session.with_permissions(moved, conversation, permissions)
		}
	Ok({ id: loaded.id, active: moved, conversation: next, ready: True })
}

## A resumed conversation that stays on the old endpoint, loaded as saved; the
## current permissions still apply to it.
kept : Session.Active, U64, Session.Conversation, Session.Permissions -> Resumed
kept = |active, id, conversation, permissions| {
	conversation_now =
		if conversation.permissions == permissions {
			conversation
		} else {
			Session.with_permissions(active, conversation, permissions)
		}
	{ id, active, conversation: conversation_now, ready: False }
}

## The top line and window title, naming the active provider and model.
title_of = |active, folder| {
	provider = active.ports.endpoint.provider.label
	View.title({ provider, model: active.model.name, folder })
}

window_title_of = |active, folder| {
	provider = active.ports.endpoint.provider.label
	View.window_title({ provider, model: active.model.name, folder })
}

## The dim warning after the title when `AGENTS.md` was cut.
warn_cut! = |instructions| {
	warn = View.instructions_cut(instructions)
	if !warn.is_empty() {
		Print.block!(warn)
	}
}

## Returns the conversation with the turn, and whether the turn ran; a failed
## request keeps the old conversation.
ask! = |active, display, conversation, prompt| {
	print! = |event| Print.text!(ChatView.event(display.thinking, event))
	match Session.ask!(active, conversation, prompt, print!) {
		Ok({ conversation: next, ending, usage }) => {
			match ending {
				Answered => {}
				GaveUp => Print.error!(ChatView.stopped)
				Interrupted => Print.block!(ChatView.interrupted)
			}
			if display.statistics {
				Print.text!(ChatView.usage(usage, active.model.context_size))
			}
			{ conversation: next, changed: True }
		}
		Err(err) => {
			Print.error!(View.error(err))
			{ conversation, changed: False }
		}
	}
}

## `/model`: pick, load and switch inside the active provider, keeping the
## conversation. When the conversation is not `here` (a failed resume), it moves
## to the model picked, even the active one. Returns what to use from now on and
## whether anything changed.
switch! = |active, conversation, here, save, folder| {
	unchanged = { active, conversation, changed: False }
	endpoint = active.ports.endpoint
	models =
		match Server.models!(active.ports) {
			Ok(list) => list
			Err(err) => {
				Print.error!(View.error_for(endpoint.provider, err))
				return unchanged
			}
		}
	model =
		match Picker.pick!(endpoint, models, Ok(active.model)) {
			Ok(m) => m
			Err(Failed) => return unchanged
			Err(Cancelled) => {
				Print.block!(View.model_unchanged)
				return unchanged
			}
			# Ctrl+C or Ctrl+D leave the cursor after the prompt.
			Err(Quit) => {
				Print.newline!()
				Print.block!(View.model_unchanged)
				return unchanged
			}
		}

	if model.id == active.model.id and here {
		Print.block!(View.already_using(model.name))
		return unchanged
	}

	# A blank line; the loading line and the result go below it.
	Print.newline!()

	match Server.select!(active.ports, model, Start.on_wait!) {
		Ok(new) => {
			(save.model!)(new.model.id) ?? {}
			Print.text!(window_title_of(new, folder))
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
			{ active: new, conversation: Session.following(new, conversation), changed: True }
		}
		Err(Interrupted) => {
			Print.line!(View.still_using(active.model.name))
			unchanged
		}
		Err(err) => {
			Print.clear_line!()
			Print.error_line!(View.error_for(endpoint.provider, err))
			unchanged
		}
	}
}

# Tests

conversation : Session.Conversation
conversation = {
	session_id: "ses_0000000000000001",
	provider: "llama.cpp",
	model: "qwen3-8b",
	messages: [],
	allowed: [],
	read: [],
	started: "2026-12-23T00:00:00Z",
	permissions: Tools.defaults,
	instructions: Err(Missing),
}

# A turn goes only to the conversation's own provider and model.
expect on_endpoint("llama.cpp", "qwen3-8b", conversation)

expect !on_endpoint("opencode-zen", "qwen3-8b", conversation)

expect !on_endpoint("llama.cpp", "other", conversation)

expect !on_endpoint("opencode-go", "qwen3-8b", { ..conversation, provider: "opencode-zen" })

# After a failed resume the conversation is not here, even on the active pair, so
# `/model` and `/provider` connect again.
expect is_here(True, "llama.cpp", "qwen3-8b", conversation)

expect !is_here(False, "llama.cpp", "qwen3-8b", conversation)

expect !is_here(True, "opencode-zen", "qwen3-8b", conversation)

# `/setup` or `/model` moves the conversation only when the endpoint changed.
expect on_pair("llama.cpp", "u", "m", "opencode-zen", "u", "m")

expect on_pair("llama.cpp", "u", "m", "llama.cpp", "v", "m")

expect on_pair("llama.cpp", "u", "m", "llama.cpp", "u", "other")

expect !on_pair("llama.cpp", "u", "m", "llama.cpp", "u", "m")
