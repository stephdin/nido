import pf.Stderr
import pf.Stdout
import ./views/Ansi
import ./views/Style
import ./views/View
import ../agent/Server

## Text out: the only writes to stdout and stderr in `cli/`. A write that
## fails is dropped; no command could do anything about it.
Print :: [].{

	## Text as it is, without a newline: a status line, a prompt, a piece of an answer.
	text! : Str => {}
	text! = |text| Stdout.write!(text) ?? {}

	line! : Str => {}
	line! = |text| Stdout.line!(text) ?? {}

	## A message on its own, after a blank line.
	block! : Str => {}
	block! = |text| text!(Style.block(text))

	## Ends the line the cursor is on, like a prompt left with Ctrl+C; at the
	## start of a line, a blank one.
	newline! : () => {}
	newline! = || text!("\n")

	## An error as a message on its own.
	error! : Str => {}
	error! = |text| Stderr.write!(Style.block(text)) ?? {}

	## An error on the line the cursor is on, where a status line stood.
	error_line! : Str => {}
	error_line! = |text| Stderr.line!(text) ?? {}

	## The status line for one step of waiting for the server or a model.
	wait! : Server.WaitEvent => {}
	wait! = |event| text!(View.wait_event(event))

	## Clears the screen.
	clear! : () => {}
	clear! = || text!(Ansi.clear_screen)

	## Erases the line the cursor is on: a status line that is over.
	clear_line! : () => {}
	clear_line! = || text!(Ansi.clear_line)

	## Erases the line above: a prompt that was answered.
	clear_above! : () => {}
	clear_above! = || text!(Ansi.clear_above)
}
