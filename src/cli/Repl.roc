import pf.Env
import pf.Path
import pf.Signal
import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./Ansi
import ./ChatView
import ./Picker
import ./Start
import ./View
import ../agent/Session

## The `› ` loop: read a line, run a command or ask the model.
Repl :: [].{
	run! : Session.Ports, Try(Str, [Unset]) => Try({}, _)
	run! = |ports, preferred| {
		var $active = match Start.run!(ports, preferred) {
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
				Ok("/clear") => {
					$messages = Session.new_history!($active)
					Stdout.line!(View.cleared)?
				}
				Ok("") => {}
				Ok(command) if command.starts_with("/") and !command.contains(" ") => {
					Stdout.line!(View.unknown_command(command))?
				}
				Ok(prompt) => {
					$messages = ask!($active, $messages, prompt)?
				}
				Err(err) => {
					return Err(err)
				}
			}
		}
		Ok({})
	}
}

## Returns the new history, or the old one if a request failed.
ask! = |active, messages, prompt| {
	match Session.ask!(active, messages, prompt, |event| Stdout.write!(ChatView.event(event)) ?? {}) {
		Ok({ history, ending, usage }) => {
			match ending {
				Answered => {}
				GaveUp => Stderr.line!(ChatView.stopped)?
				Interrupted => Stdout.line!(ChatView.interrupted)?
			}
			Stdout.write!(ChatView.usage(usage, active.model.context_size))?
			Ok(history)
		}
		Err(err) => {
			Stderr.line!(View.error(err))?
			Ok(messages)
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
