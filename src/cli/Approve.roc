import pf.Stdout
import ./Ansi
import ./Input
import ./Read
import ./ToolView
import ../agent/Session
import ../agent/Tools

## `Session.Ports.approve!`: show a change, then ask until the answer is y, n
## or a; after n, ask why.
Approve :: [].{

	## Anything else asks again, so a stray Enter never approves.
	## Ctrl+C or Ctrl+D: `Stop`, also at the reason.
	ask! : Tools.Action => Tools.Approval
	ask! = |action| {
		Stdout.write!(ToolView.preview(action)) ?? {}
		while True {
			answer =
				match Read.line!(ToolView.approve_prompt) {
					Typed(line) => {
						Stdout.write!(Ansi.clear_above) ?? {}
						Input.answer(line)
					}
					Garbled => {
						Stdout.write!(Ansi.clear_above) ?? {}
						Invalid
					}
					# Ctrl+C or Ctrl+D: leave the cursor after the question.
					Interrupted | Closed => {
						Stdout.line!("") ?? {}
						return Stop
					}
				}
			match answer {
				Yes => return Allow
				Always => return AllowAlways
				No => return reason!()
				Invalid => {}
			}
		}
	}
}

## The reason after n, for the model; Enter skips it.
reason! = ||
	match Read.line!(ToolView.why_prompt) {
		Typed(line) => Deny(line.trim())
		Garbled => Deny("")
		Interrupted | Closed => {
			Stdout.line!("") ?? {}
			Stop
		}
	}
