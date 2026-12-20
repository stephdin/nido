import pf.Signal
import pf.Stdin
import pf.Stdout

## Reading one line after a prompt. A Ctrl+C is acknowledged right here, where
## it is noticed, so no caller has to.
Read :: [].{

	## What a read returned. `Closed`: Ctrl+D, or input that failed.
	## `Garbled`: a line that isn't UTF-8; it is consumed, the next read goes on after it.
	Line : [Typed(Str), Interrupted, Closed, Garbled]

	## The line after `prompt` (printed first), without its newline.
	line! : Str => Line
	line! = |prompt| {
		Stdout.write!(prompt) ?? {}
		match Stdin.line!() {
			Ok(text) => Typed(text)
			Err(Interrupted) => {
				_ = Signal.poll!()
				Interrupted
			}
			Err(EndOfInput) | Err(StdinErr(_)) => Closed
			Err(BadUtf8(_)) => Garbled
		}
	}
}
