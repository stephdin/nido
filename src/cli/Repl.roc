import pf.Env
import pf.Path
import pf.Signal
import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./Ansi
import ./ChatView
import ./Picker
import ./Setup
import ./Start
import ./View
import ../agent/Server
import ../agent/Session

## The `› ` loop: read a line, run a command or ask the model.
Repl :: [].{

	## What `nido.conf` said. `fresh`: there is no `nido.conf` yet, so the setup runs first.
	Options : { preferred : Try(Str, [Unset]), display : Session.Display, permissions : Session.Permissions, fresh : Bool }

	## The setup if needed, start-up, then the loop until `/exit`, Ctrl+D or Ctrl+C.
	run! : Session.Ports, Options => Try({}, _)
	run! = |given, options| {
		ready = if (options.fresh) Setup.first!(given, options.display) else Ok({ ports: given, display: options.display })
		{ ports, display } = match ready {
			Ok(r) => r
			Err(Quit) => {
				Stdout.line!("")?
				return Ok({})
			}
		}

		var $display = display
		var $active = match Start.run!(ports, options.preferred) {
			Ok(active) => active
			# Ctrl+C or Ctrl+D: leave quietly, on a new line.
			Err(Quit) => {
				Stdout.line!("")?
				return Ok({})
			}
			Err(Failed) => return Err(Exit(1))
		}

		folder =
			match Env.cwd!() {
				Ok(path) => Path.display(path)
				Err(_) => "."
			}
		Stdout.line!(View.title({ model: $active.model, folder }))?

		var $conversation = Session.new_conversation!($active, options.permissions)
		while True {
			# A Ctrl+C left pending would interrupt the next read too.
			_ = Signal.poll!()
			Stdout.write!(View.prompt)?

			match Stdin.line!().map_ok(Str.trim) {
				Ok("/exit") => {
					break
				}
				Err(Interrupted) | Err(EndOfInput) => {
					Stdout.line!("")?
					break
				}
				Ok("/help") => {
					Stdout.write!(View.block(View.help))?
				}
				Ok("/model") => {
					$active = switch!($active)?
				}
				Ok("/setup") => {
					changed = Setup.change!($active, $display)
					$active = changed.active
					$display = changed.display
				}
				Ok("/new") => {
					$conversation = Session.new_conversation!($active, $conversation.permissions)
					Stdout.write!(Ansi.clear_screen)?
					Stdout.line!(View.title({ model: $active.model, folder }))?
				}
				Ok("/tools") => {
					match Setup.tools!($active, $conversation.permissions) {
						Ok(permissions) => {
							$conversation = Session.with_permissions($active, $conversation, permissions)
						}
						Err(Cancelled) => {}
					}
				}
				Ok("") => {}
				Ok(command) if command.starts_with("/") and !command.contains(" ") => {
					Stdout.write!(View.block(View.unknown_command(command)))?
				}
				Ok(prompt) => {
					$conversation = ask!($active, $display, $conversation, prompt)?
				}
				Err(err) => {
					return Err(err)
				}
			}
		}
		Ok({})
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
switch! = |active| {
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
