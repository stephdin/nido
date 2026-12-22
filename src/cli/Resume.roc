import pf.Stdout
import ./Input
import ./Read
import ./View
import ../agent/Transcript

## The sessions picker: the saved sessions, then an id at a `sessions › ` prompt.
Resume :: [].{

	## `Cancelled`: Enter. `Empty`: there are no saved sessions. `Quit`: Ctrl+C
	## or Ctrl+D. `Failed`: the list could not be read; the error is printed.
	pick! : Transcript.Store, Try(U64, [Unsaved]), U64 => PickResult
	pick! = |store, current, now_ms| {
		summaries =
			match (store.recent!)(limit) {
				Ok(list) => list
				Err(StoreErr(message)) => return failed!(message)
			}
		Stdout.write!(View.block(View.sessions(summaries, current, now_ms))) ?? {}
		if summaries.is_empty() {
			return Err(Empty)
		}
		Stdout.line!(View.sessions_hint) ?? {}
		while True {
			choice =
				match Read.line!(View.sessions_prompt) {
					Typed(line) => Input.session_id(line)
					Garbled => Invalid
					Interrupted | Closed => return Err(Quit)
				}
			match choice {
				Id(id) =>
					match summaries.keep_if(|summary| summary.id == id).first() {
						Ok(summary) => return Ok(summary)
						Err(_) => Stdout.line!(View.not_listed) ?? {}
					}
				Empty => return Err(Cancelled)
				Invalid => Stdout.line!(View.not_listed) ?? {}
			}
		}
	}
}

## What the picker returns.
PickResult : Try(Transcript.Summary, [Cancelled, Empty, Quit, Failed])

## How many sessions the picker shows.
limit : U64
limit = 10

failed! = |message| {
	Stdout.write!(View.block(View.sessions_read_failed(message))) ?? {}
	Err(Failed)
}
