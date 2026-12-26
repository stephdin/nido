import ./Input
import ./Print
import ./Read
import ./views/ErrorView
import ./views/ListView
import ../llm/Llm
import ../llm/Models

## Questions with an answer to type: the loop that asks until a line is an
## answer, the numbered lists on top of it, and a line of free text.
Pick :: [].{

	## What came back from a question. `Empty` is Enter; `Left` is Ctrl+C or
	## Ctrl+D, with the cursor still after the prompt. What they mean is the
	## caller's to say.
	Answer(a) : [Chosen(a), Empty, Left]

	## Asks at `prompt` until `parse` accepts a line. `garbled` says what a line
	## that isn't UTF-8 does: ask again, or leave the question.
	ask! : Str, [AskAgain, Leave], (Str -> [Chosen(a), Empty, Invalid]) => Answer(a)
	ask! = |prompt, garbled, parse| {
		while True {
			answer =
				match Read.line!(prompt) {
					Typed(line) => parse(line)
					Garbled if garbled == AskAgain => Invalid
					Garbled | Interrupted | Closed => return Left
				}
			match answer {
				Chosen(value) => return Chosen(value)
				Empty => return Empty
				Invalid => Print.line!(ListView.not_listed)
			}
		}
	}

	## One of `View`'s questions at `prompt`; Enter keeps `current`.
	option! = |{ question, items }, current, prompt| {
		labels = items.map(|(label, note, _)| (label, note))
		chosen = items.keep_if(|(_, _, value)| value == current).map(|(label, _, _)| label)
		Print.line!(ListView.options(question, labels, chosen.first() ?? ""))
		match ask!(prompt, Leave, |line| Input.choice(items, line)) {
			Chosen((_, _, value)) => Ok(value)
			Empty => Ok(current)
			Left => Err(Cancelled)
		}
	}

	## Why no model was picked. `Cancelled`: Enter keeps the current one. `Left`:
	## Ctrl+C or Ctrl+D. `Failed`: the list is empty; the error is printed.
	ModelErr : [Cancelled, Left, Failed]

	## One of `models`, which the caller just asked `endpoint` for. Without a
	## current model there is nothing to keep, so Enter asks again.
	model! :
		Llm.Endpoint, List(Models.Model), Try(Models.Model, [None]) => Try(Models.Model, ModelErr)
	model! = |endpoint, models, current| {
		if models.is_empty() {
			Print.error!(ErrorView.error_for(endpoint.provider, NoModels(endpoint.url)))
			return Err(Failed)
		}

		Print.line!(ListView.picker(models, current))
		while True {
			match ask!(ListView.pick_prompt, AskAgain, |line| Input.choice(models, line)) {
				Chosen(model) => return Ok(model)
				Empty if current.is_ok() => return Err(Cancelled)
				Empty => {}
				Left => return Err(Left)
			}
		}
	}

	## One line after `prompt`. Ctrl+C, Ctrl+D or a garbled line cancel.
	read! : Str => Try(Str, [Cancelled])
	read! = |prompt|
		match Read.line!(prompt) {
			Typed(line) => Ok(line)
			_ => Err(Cancelled)
		}
}
