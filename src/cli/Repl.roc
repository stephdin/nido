import pf.Signal
import pf.Stderr
import pf.Stdout
import ./Ansi
import ./ChatView
import ./Input
import ./Picker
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
				Stdout.line!("")?
				return Ok({})
			}
		}
		state = { display, env, api_key_env }
		started = match start!(ports, writes, state, options.preferred) {
			Ok(ok) => ok
			# Ctrl+C or Ctrl+D: leave quietly, on a new line.
			Err(Quit) => {
				Stdout.line!("")?
				return Ok({})
			}
			Err(Failed) => return Err(Exit(1))
		}
		var $display = started.state.display
		var $env = started.state.env
		var $api_key_env = started.state.api_key_env
		var $active = started.active

		folder = $active.ports.project.folder
		Stdout.line!(title_of($active, folder))?

		var $conversation = Session.new_conversation!($active, options.permissions)
		var $session = Err(Unsaved)
		var $store_warned = store_problem.is_ok()
		warn_cut!($conversation.instructions)?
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
						Stdout.line!("")?
						break
					}
				}
			match Input.command(line) {
				Empty => {}
				Quit => break
				Help => Stdout.write!(View.block(View.help))?
				Model => {
					$active = switch!($active, writes.config, folder)?
				}
				Setup => {
					changed = Setup.change!($active, writes, $env, $api_key_env, $display)
					$active = changed.active
					$display = changed.display
					$env = changed.env
					$api_key_env = changed.api_key_env
					Stdout.write!(window_title_of($active, folder))?
				}
				New => {
					$conversation = Session.new_conversation!($active, $conversation.permissions)
					$session = Err(Unsaved)
					Stdout.write!(Ansi.clear_screen)?
					Stdout.line!(title_of($active, folder))?
					warn_cut!($conversation.instructions)?
				}
				Tools => {
					match Setup.tools!(writes.config, $conversation.permissions) {
						Ok(p) => {
							$conversation = Session.with_permissions($active, $conversation, p)
							match $session {
								Ok(_) => {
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
								Err(Unsaved) => {}
							}
						}
						Err(Cancelled) => {}
					}
				}
				Context => {
					prompt = Session.prompt_text($conversation.messages) ?? ""
					tools = Tools.offered($conversation.permissions).map(|tool| tool.name)
					Stdout.write!(
						View.block(
							View.context({
								prompt,
								tools,
								messages: $conversation.messages,
							}),
						),
					)?
				}
				Resume(Ok(id)) => {
					match resume!($active, store, id, $conversation.permissions) {
						Ok(resumed) => {
							$conversation = resumed.conversation
							$session = Ok(resumed.id)
						}
						Err(Unchanged) => {}
					}
				}
				Resume(Err(Unnumbered)) => {
					now_ms = ($active.ports.clock.ms!)()
					match Resume.pick!(store, $session, now_ms) {
						Ok(summary) =>
							match resume!($active, store, summary.id, $conversation.permissions) {
								Ok(resumed) => {
									$conversation = resumed.conversation
									$session = Ok(resumed.id)
								}
								Err(Unchanged) => {}
							}
						Err(Cancelled) => Stdout.write!(View.block(View.session_unchanged))?
						Err(Empty) => {}
						Err(Quit) =>
							Stdout.write!("\n${View.block(View.session_unchanged)}")?
						Err(Failed) => {}
					}
				}
				Unknown(command) => Stdout.write!(View.block(View.unknown_command(command)))?
				Message(prompt) => {
					result = ask!($active, $display, $conversation, prompt)?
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

## The dim warning after the title when `sessions.db` cannot be used.
warn_store! = |problem| {
	match problem {
		Ok(reason) => Stdout.write!(View.block(View.sessions_off(reason))) ?? {}
		Err(None) => {}
	}
}

## Save the conversation; a failure prints one warning and keeps the old id.
save_and_track! = |active, store, session, conversation, warned| {
	match save_session!(active, store, session, conversation) {
		Ok(id) => { session: Ok(id), warned }
		Err(StoreErr(message)) => {
			if !warned {
				Stdout.write!(View.block(View.sessions_save_failed(message))) ?? {}
			}
			{ session, warned: True }
		}
	}
}

## The store call for one save: the provider, model and folder come from `active`.
save_session! = |active, store, session, conversation| {
	now_ms = (active.ports.clock.ms!)()
	(store.save!)({
		id: session,
		conversation,
		provider: active.ports.endpoint.provider.name,
		model: active.model.id,
		folder: active.ports.project.folder,
		now_ms,
	})
}

## Load a session, apply the current permissions and print it. `Unchanged`: it
## was missing or could not be read, and the note is printed.
resume! = |active, store, id, permissions| {
	loaded =
		match (store.load!)(id) {
			Ok(stored) => stored
			Err(Missing) => {
				Stdout.write!(View.block(View.session_missing(id))) ?? {}
				return Err(Unchanged)
			}
			Err(StoreErr(message)) => {
				Stdout.write!(View.block(View.sessions_read_failed(message))) ?? {}
				return Err(Unchanged)
			}
		}
	restored =
		if loaded.conversation.session_id.is_empty() {
			{ ..loaded.conversation, session_id: Session.new_session_id!(active) }
		} else {
			loaded.conversation
		}
	conversation =
		if restored.permissions == permissions {
			restored
		} else {
			Session.with_permissions(active, restored, permissions)
		}
	folder = active.ports.project.folder
	title = Transcript.title(conversation.messages)
	Stdout.write!(Ansi.clear_screen) ?? {}
	Stdout.line!(title_of(active, folder)) ?? {}
	Stdout.write!(View.block(View.resumed(loaded.id, title, conversation.messages.len()))) ?? {}
	Ok({ id: loaded.id, conversation })
}

## The top line and window title, naming the active provider and model.
title_of = |active, folder| {
	provider = active.ports.endpoint.provider.label
	View.title({ provider, model: active.model, folder })
}

window_title_of = |active, folder| {
	provider = active.ports.endpoint.provider.label
	View.window_title({ provider, model: active.model, folder })
}

## The dim warning after the title when `AGENTS.md` was cut.
warn_cut! = |instructions| {
	warn = View.instructions_cut(instructions)
	if warn.is_empty() {
		Ok({})
	} else {
		Stdout.write!(View.block(warn))
	}
}

## Returns the conversation with the turn, and whether the turn ran; a failed
## request keeps the old conversation.
ask! = |active, display, conversation, prompt| {
	print! = |event| Stdout.write!(ChatView.event(display.thinking, event)) ?? {}
	match Session.ask!(active, conversation, prompt, print!) {
		Ok({ conversation: next, ending, usage }) => {
			match ending {
				Answered => {}
				GaveUp => Stderr.write!(View.block(ChatView.stopped))?
				Interrupted => Stdout.write!(View.block(ChatView.interrupted))?
			}
			if display.statistics {
				Stdout.write!(ChatView.usage(usage, active.model.context_size))?
			}
			Ok({ conversation: next, changed: True })
		}
		Err(err) => {
			Stderr.write!(View.block(View.error(err)))?
			Ok({ conversation, changed: False })
		}
	}
}

## `/model`: pick, load, switch. Returns what to use from now on.
switch! = |active, save, folder| {
	model =
		match Picker.pick!(active.ports, Ok(active.model)) {
			Ok(m) => m
			Err(Failed) => return Ok(active)
			Err(Cancelled) => {
				Stdout.write!(View.block(View.model_unchanged))?
				return Ok(active)
			}
			# Ctrl+C or Ctrl+D leave the cursor after the prompt.
			Err(Quit) => {
				Stdout.write!("\n${View.block(View.model_unchanged)}")?
				return Ok(active)
			}
		}

	if model.id == active.model.id {
		Stdout.write!(View.block(View.already_using(model.name)))?
		return Ok(active)
	}

	# A blank line; the loading line and the result go below it.
	Stdout.write!("\n")?

	match Server.select!(active.ports, model, Start.on_wait!) {
		Ok(new) => {
			(save.model!)(new.model.id) ?? {}
			Stdout.write!(window_title_of(new, folder))?
			Stdout.line!(View.switched(new.model.name))?
			Ok(new)
		}
		Err(Interrupted) => {
			Stdout.line!(View.still_using(active.model.name))?
			Ok(active)
		}
		Err(err) => {
			Stdout.write!(Ansi.clear_line)?
			Stderr.line!(View.error_for(active.ports.endpoint.provider, err))?
			Ok(active)
		}
	}
}
