import pf.Signal
import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./View
import ../agent/Input
import ../agent/Server
import ../agent/Session
import ../llm/Models

## The model picker: the numbered list, then a number at the `model › ` prompt.
Picker :: [].{

	## `Cancelled`: Enter while there is a current model. `Quit`: Ctrl+C or
	## Ctrl+D. `Failed`: no list to show; the error is printed.
	pick! : Session.Ports, Try(Models.Model, [None]) => Try(Models.Model, [Cancelled, Quit, Failed])
	pick! = |ports, current| {
		models =
			match Server.models!(ports) {
				Ok([]) => return failed!(NoModels(ports.client.base_url))
				Ok(list) => list
				Err(err) => return failed!(err)
			}

		Stdout.line!(View.picker(models, current)) ?? {}
		while True {
			Stdout.write!(View.pick_prompt) ?? {}
			match Stdin.line!() {
				Ok(line) => {
					match Input.choice(models, line) {
						Chosen(m) => return Ok(m)
						Empty if current.is_ok() => return Err(Cancelled)
						Empty => {}
						Invalid => Stdout.line!(View.not_listed) ?? {}
					}
				}
				Err(BadUtf8(_)) => Stdout.line!(View.not_listed) ?? {}
				Err(Interrupted) => {
					_ = Signal.poll!()
					return Err(Quit)
				}
				Err(_) => return Err(Quit)
			}
		}
	}
}

failed! = |err| {
	Stderr.write!(View.block(View.error(err))) ?? {}
	Err(Failed)
}
