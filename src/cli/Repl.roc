import pf.Signal
import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./View
import ../agent/Session

## The `> ` loop: read a line, run a command or ask the model.
Repl :: [].{
	run! : Session.Deps => Try({}, _)
	run! = |deps| {
		var $messages = Session.new_history!(deps)
		while True {
			# HttpTransport acknowledges Ctrl+C during requests. This catches one
			# pressed at any other moment, or the next read is interrupted too.
			_ = Signal.poll!()
			Stdout.write!(View.prompt)?
			match Stdin.line!().map_ok(Str.trim) {
				Ok("/exit") => {
					break
				}
				# Ctrl+C or Ctrl+D at the prompt: leave quietly, on a new line.
				Err(Interrupted) | Err(EndOfInput) => {
					Stdout.line!("")?
					break
				}
				Ok("/models") => {
					show_models!(deps)?
				}
				Ok("/clear") => {
					$messages = Session.new_history!(deps)
					Stdout.line!(View.cleared)?
				}
				Ok("") => {}
				Ok(command) if command.starts_with("/") and !command.contains(" ") => {
					Stdout.line!(View.unknown_command(command))?
				}
				Ok(prompt) => {
					$messages = ask!(deps, $messages, prompt)?
				}
				Err(err) => {
					return Err(err)
				}
			}
		}
		Ok({})
	}
}

## Ask the model and print each step. Returns the new history, which stays
## unchanged if a request failed.
ask! = |deps, messages, prompt| {
	match Session.ask!(deps, messages, prompt, |event| Stdout.write!(View.event(event)) ?? {}) {
		Ok({ history, ending, usage }) => {
			match ending {
				Answered => {}
				GaveUp => Stderr.line!(View.stopped)?
				Interrupted => Stdout.line!(View.interrupted)?
			}
			Stdout.write!(View.usage(usage, deps.model.context_size))?
			Ok(history)
		}
		Err(err) => {
			Stderr.line!(View.error(err))?
			Ok(messages)
		}
	}
}

show_models! = |deps| {
	match Session.models!(deps) {
		Ok(list) => Stdout.line!(View.models(deps.client.base_url, list, deps.model.id))
		Err(err) => Stderr.line!(View.error(err))
	}
}
