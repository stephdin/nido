import pf.Stderr
import pf.Stdout
import ./Input
import ./Read
import ./View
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
				Ok([]) => return failed!(ports.endpoint.provider, NoModels(ports.endpoint.url))
				Ok(list) => list
				Err(err) => return failed!(ports.endpoint.provider, err)
			}

		Stdout.line!(View.picker(models, current)) ?? {}
		while True {
			choice =
				match Read.line!(View.pick_prompt) {
					Typed(line) => Input.choice(models, line)
					Garbled => Invalid
					Interrupted | Closed => return Err(Quit)
				}
			match choice {
				Chosen(m) => return Ok(m)
				Empty if current.is_ok() => return Err(Cancelled)
				Empty => {}
				Invalid => Stdout.line!(View.not_listed) ?? {}
			}
		}
	}
}

failed! = |provider, err| {
	Stderr.write!(View.block(View.error_for(provider, err))) ?? {}
	Err(Failed)
}
