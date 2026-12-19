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
import ../agent/Session

## The `› ` loop: read a line, run a command or ask the model.
Repl :: [].{

	## `fresh`: there is no `nido.conf` yet, so the setup runs first.
	run! : Session.Ports, { preferred : Try(Str, [Unset]), display : ChatView.Display, fresh : Bool } => Try({}, _)
	run! = |given, start| {
		ready = if (start.fresh) Setup.first!(given, start.display) else Ok({ ports: given, display: start.display })
		{ ports, display } = match ready {
			Ok(r) => r
			Err(Quit) => {
				Stdout.line!("")?
				return Ok({})
			}
		}

		var $display = display
		var $active = match Start.run!(ports, start.preferred) {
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

		var $messages = Session.new_history!($active)
		# Tools the user said "always" to; `/new` forgets them.
		var $allowed = []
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
					Stdout.line!(View.help)?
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
					$messages = Session.new_history!($active)
					$allowed = []
					Stdout.write!(Ansi.clear_screen)?
					Stdout.line!(View.title({ model: $active.model, folder }))?
				}
				Ok("") => {}
				Ok(command) if command.starts_with("/") and !command.contains(" ") => {
					Stdout.line!(View.unknown_command(command))?
				}
				Ok(prompt) => {
					asked = ask!($active, $display, { messages: $messages, allowed: $allowed }, prompt)?
					$messages = asked.messages
					$allowed = asked.allowed
				}
				Err(err) => {
					return Err(err)
				}
			}
		}
		Ok({})
	}
}

## Returns the new history and allowed tools, or the old ones if a request failed.
ask! = |active, display, conversation, prompt| {
	match Session.ask!(active, conversation.messages, conversation.allowed, prompt, |event| Stdout.write!(ChatView.event(display.thinking, event)) ?? {}) {
		Ok({ history, ending, usage, allowed }) => {
			match ending {
				Answered => {}
				GaveUp => Stderr.line!(ChatView.stopped)?
				Interrupted => Stdout.line!(ChatView.interrupted)?
			}
			if display.statistics {
				Stdout.write!(ChatView.usage(usage, active.model.context_size))?
			}
			Ok({ messages: history, allowed })
		}
		Err(err) => {
			Stderr.line!(View.error(err))?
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
				Stdout.line!(View.pick_canceled)?
				return Ok(active)
			}
			# Ctrl+C or Ctrl+D leave the cursor after the prompt.
			Err(Quit) => {
				Stdout.line!("")?
				Stdout.line!(View.pick_canceled)?
				return Ok(active)
			}
		}

	if model.id == active.model.id {
		Stdout.line!(View.already_using(model.name))?
		return Ok(active)
	}

	match Session.select!(active.ports, model, Start.on_wait!) {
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
