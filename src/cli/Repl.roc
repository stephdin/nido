import pf.Signal
import pf.Stderr
import pf.Stdout
import ./Ansi
import ./ChatView
import ./Input
import ./Picker
import ./Read
import ./Setup
import ./Start
import ./View
import ../agent/Server
import ../agent/Session
import ../agent/Tools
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
	run! : Session.Ports, Config.Save, Options => Try({}, _)
	run! = |given, save, options| {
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
		warn_cut!($conversation.instructions)?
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
					Stdout.write!(Ansi.clear_screen)?
					Stdout.line!(View.title({ model: $active.model, folder }))?
					warn_cut!($conversation.instructions)?
				}
				Tools => {
					match Setup.tools!(save, $conversation.permissions) {
						Ok(p) => {
							$conversation = Session.with_permissions($active, $conversation, p)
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
				Unknown(command) => Stdout.write!(View.block(View.unknown_command(command)))?
				Message(prompt) => {
					$conversation = ask!($active, $display, $conversation, prompt)?
				}
			}
		}
		Ok({})
	}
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

## Returns the conversation with the turn, or the old one if a request failed.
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
			Ok(next)
		}
		Err(err) => {
			Stderr.write!(View.block(View.error(err)))?
			Ok(conversation)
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
