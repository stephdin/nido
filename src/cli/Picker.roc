import ./Input
import ./Print
import ./Read
import ./View
import ../llm/Llm
import ../llm/Models

## The model picker: the numbered list, then a number at the `model › ` prompt.
Picker :: [].{

	## The model in use, if any.
	Current : Try(Models.Model, [None])

	## Why no model was picked.
	PickErr : [Cancelled, Quit, Failed]

	## One of `models`, which the caller just asked `endpoint` for. `Cancelled`:
	## Enter while there is a current model. `Quit`: Ctrl+C or Ctrl+D. `Failed`:
	## the list is empty; the error is printed.
	pick! : Llm.Endpoint, List(Models.Model), Current => Try(Models.Model, PickErr)
	pick! = |endpoint, models, current| {
		if models.is_empty() {
			Print.error!(View.error_for(endpoint.provider, NoModels(endpoint.url)))
			return Err(Failed)
		}

		Print.line!(View.picker(models, current))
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
				Invalid => Print.line!(View.not_listed)
			}
		}
	}
}
