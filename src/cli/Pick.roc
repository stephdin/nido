import ./Input
import ./Print
import ./Read
import ./View

## Questions with an answer to type: a numbered list, or a line of text.
Pick :: [].{

	## One of `View`'s questions at `prompt`; Enter keeps `current`.
	option! = |{ question, items }, current, prompt| {
		labels = items.map(|(label, note, _)| (label, note))
		chosen = items.keep_if(|(_, _, value)| value == current).map(|(label, _, _)| label)
		Print.line!(View.options(question, labels, chosen.first() ?? ""))
		while True {
			input = read!(prompt)?
			match Input.choice(items, input) {
				Chosen((_, _, value)) => return Ok(value)
				Empty => return Ok(current)
				Invalid => Print.line!(View.not_listed)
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
