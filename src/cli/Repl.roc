import pf.Env
import pf.Path
import pf.Signal
import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./Ansi
import ./View
import ../agent/Session
import ../llm/Models

## Start-up (server, model) and the `› ` loop: read a line, run a command or ask the model.
Repl :: [].{
	run! : Session.Ports, Try(Str, [Unset]) => Try({}, _)
	run! = |ports, preferred| {
		var $deps = match start!(ports, preferred) {
			Ok(deps) => deps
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
		Stdout.line!(View.title({ model: $deps.model, folder }))?

		var $messages = Session.new_history!($deps)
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
					$deps = switch!($deps)?
				}
				Ok("/clear") => {
					$messages = Session.new_history!($deps)
					Stdout.line!(View.cleared)?
				}
				Ok("") => {}
				Ok(command) if command.starts_with("/") and !command.contains(" ") => {
					Stdout.line!(View.unknown_command(command))?
				}
				Ok(prompt) => {
					$messages = ask!($deps, $messages, prompt)?
				}
				Err(err) => {
					return Err(err)
				}
			}
		}
		Ok({})
	}
}

## Connect, then use the preferred model or let the user pick one. Errors are
## printed here; `Quit` is Ctrl+C or Ctrl+D.
start! = |ports, preferred| {
	Stdout.write!(View.connecting(ports.client.base_url)) ?? {}
	models =
		match Session.connect!(ports, on_wait!) {
			Ok(list) => list
			Err(Interrupted) => return Err(Quit)
			Err(err) => {
				Stdout.line!(View.not_connected) ?? {}
				Stderr.line!(View.error(err)) ?? {}
				return Err(Failed)
			}
		}

	var $next = Session.start(models, preferred)
	var $picked = False
	while True {
		model =
			match $next {
				Ok(m) => m
				Err(Pick) => {
					# The first time, the name replaces the connecting line.
					if !$picked {
						Stdout.write!(View.not_connected) ?? {}
					}
					$picked = True
					match pick!(ports, Err(None)) {
						Ok(m) => m
						Err(Interrupted) | Err(EndOfInput) => return Err(Quit)
						Err(NoModels(url)) => return failed!(NoModels(url))
						Err(Unreachable(url)) => return failed!(Unreachable(url))
						Err(TransportErr(msg)) => return failed!(TransportErr(msg))
						Err(BadStatus(code, body)) => return failed!(BadStatus(code, body))
						Err(InvalidJson(msg)) => return failed!(InvalidJson(msg))
						Err(_) => return Err(Failed)
					}
				}
			}

		match Session.use!(ports, model, on_wait!) {
			Ok(deps) => {
				# After a pick, the title starts on a clean screen.
				if $picked {
					Stdout.write!(Ansi.clear_screen) ?? {}
				}
				return Ok(deps)
			}
			Err(Interrupted) => return Err(Quit)
			Err(LoadFailed(name)) => {
				Stdout.write!(Ansi.clear_line) ?? {}
				Stderr.line!(View.error(LoadFailed(name))) ?? {}
				$picked = True
				$next = Err(Pick)
			}
			Err(err) => {
				Stdout.write!(Ansi.clear_line) ?? {}
				return failed!(err)
			}
		}
	}
}

failed! = |err| {
	Stderr.line!(View.error(err)) ?? {}
	Err(Failed)
}

## `/model`: pick, load, switch. Returns the deps to use from now on.
switch! = |deps| {
	model =
		match pick!(deps.ports, Ok(deps.model)) {
			Ok(m) => m
			Err(Cancelled) => {
				Stdout.line!(View.pick_canceled)?
				return Ok(deps)
			}
			Err(Interrupted) | Err(EndOfInput) => {
				Stdout.line!("")?
				Stdout.line!(View.pick_canceled)?
				return Ok(deps)
			}
			Err(NoModels(url)) => return shown!(deps, NoModels(url))
			Err(Unreachable(url)) => return shown!(deps, Unreachable(url))
			Err(TransportErr(msg)) => return shown!(deps, TransportErr(msg))
			Err(BadStatus(code, body)) => return shown!(deps, BadStatus(code, body))
			Err(InvalidJson(msg)) => return shown!(deps, InvalidJson(msg))
			Err(err) => return Err(err)
		}

	if model.id == deps.model.id {
		Stdout.line!(View.already_using(model.name))?
		return Ok(deps)
	}

	match Session.use!(deps.ports, model, on_wait!) {
		Ok(new) => {
			Stdout.line!(View.switched(new.model.name))?
			Ok(new)
		}
		Err(Interrupted) => {
			Stdout.line!(View.still_using(deps.model.name))?
			Ok(deps)
		}
		Err(err) => {
			Stdout.write!(Ansi.clear_line)?
			shown!(deps, err)
		}
	}
}

## Print the error, keep the deps.
shown! = |deps, err| {
	Stderr.line!(View.error(err))?
	Ok(deps)
}

## The numbered list, then a number. An empty line is `Cancelled` when there
## is a current model, else it asks again.
pick! : Session.Ports, Try(Models.Model, [None]) => Try(Models.Model, _)
pick! = |ports, current| {
	models = Session.models!(ports)?
	if models.is_empty() {
		return Err(NoModels(ports.client.base_url))
	}

	Stdout.line!(View.picker(models, current))?
	while True {
		Stdout.write!(View.pick_prompt)?
		match Stdin.line!() {
			Ok(line) => {
				match Session.choice(models, line) {
					Chosen(m) => return Ok(m)
					Empty => {
						if current.is_ok() {
							return Err(Cancelled)
						}
					}
					Invalid => Stdout.line!(View.not_listed)?
				}
			}
			Err(Interrupted) => {
				_ = Signal.poll!()
				return Err(Interrupted)
			}
			Err(err) => return Err(err)
		}
	}
}

on_wait! = |event| Stdout.write!(View.wait_event(event)) ?? {}

## Returns the new history, or the old one if a request failed.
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
