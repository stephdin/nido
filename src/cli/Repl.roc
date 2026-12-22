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

## The `› ` loop: read a line, run a command or ask the model.
Repl :: [].{

	## What `nido.conf` said. `fresh`: there is no `nido.conf` yet, so the setup runs first.
	Options : {
		preferred : Try(Str, [Unset]),
		display : Config.Display,
		permissions : Session.Permissions,
		fresh : Bool,
	}

	## The setup if needed, start-up, then the loop until `/exit`, Ctrl+D or Ctrl+C.
	run! : Session.Ports, Config.Save, Transcript.Store, Try(Str, [None]), Options => Try({}, _)
	run! = |given, save, store, store_problem, options| {
		ready =
			if options.fresh {
				Setup.first!(given, save, options.display)
			} else {
				Ok({ ports: given, display: options.display })
			}
		{ ports, display } = match ready {
			Ok(r) => r
			Err(Quit) => {
				Stdout.line!("")?
				return Ok({})
			}
		}

		var $display = display
		var $active = match Start.run!(ports, save, options.preferred) {
			Ok(active) => active
			# Ctrl+C or Ctrl+D: leave quietly, on a new line.
			Err(Quit) => {
				Stdout.line!("")?
				return Ok({})
			}
			Err(Failed) => return Err(Exit(1))
		}

		folder = $active.ports.project.folder
		Stdout.line!(View.title({ model: $active.model, folder }))?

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
					$active = switch!($active, save, folder)?
				}
				Setup => {
					changed = Setup.change!($active, save, $display)
					$active = changed.active
					$display = changed.display
					Stdout.write!(View.window_title({ model: $active.model, folder }))?
				}
				New => {
					$conversation = Session.new_conversation!($active, $conversation.permissions)
					$session = Err(Unsaved)
					Stdout.write!(Ansi.clear_screen)?
					Stdout.line!(View.title({ model: $active.model, folder }))?
					warn_cut!($conversation.instructions)?
				}
				Tools => {
					match Setup.tools!(save, $conversation.permissions) {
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

## The store call for one save: the model and folder come from `active`.
save_session! = |active, store, session, conversation| {
	now_ms = (active.ports.clock.ms!)()
	(store.save!)({
		id: session,
		conversation,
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
	conversation =
		if loaded.conversation.permissions == permissions {
			loaded.conversation
		} else {
			Session.with_permissions(active, loaded.conversation, permissions)
		}
	folder = active.ports.project.folder
	title = Transcript.title(conversation.messages)
	Stdout.write!(Ansi.clear_screen) ?? {}
	Stdout.line!(View.title({ model: active.model, folder })) ?? {}
	Stdout.write!(View.block(View.resumed(loaded.id, title, conversation.messages.len()))) ?? {}
	Ok({ id: loaded.id, conversation })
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
			Stdout.write!(View.window_title({ model: new.model, folder }))?
			Stdout.line!(View.switched(new.model.name))?
			Ok(new)
		}
		Err(Interrupted) => {
			Stdout.line!(View.still_using(active.model.name))?
			Ok(active)
		}
		Err(err) => {
			Stdout.write!(Ansi.clear_line)?
			Stderr.line!(View.error(err))?
			Ok(active)
		}
	}
}
