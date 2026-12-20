import pf.Signal
import pf.Stdin
import pf.Stdout
import ./ChatView
import ../agent/Input
import ../agent/Session
import ../agent/Tools

## `Session.Ports.approve!`: show a change, then ask until the answer is y, n
## or a; after n, ask why.
Approve :: [].{

	## Anything else asks again, so a stray Enter never approves.
	## Ctrl+C or Ctrl+D: `Stop`, also at the reason.
	ask! : Tools.Action => [Allow, AllowAlways, Deny(Str), Stop]
	ask! = |action| {
		Stdout.write!(ChatView.preview(action)) ?? {}
		while True {
			Stdout.write!(ChatView.approve_prompt) ?? {}
			match Stdin.line!() {
				Ok(line) => {
					match Input.answer(line) {
						Yes => return Allow
						Always => return AllowAlways
						No => return reason!()
						Invalid => {}
					}
				}
				Err(BadUtf8(_)) => {}
				Err(Interrupted) => {
					_ = Signal.poll!()
					Stdout.line!("") ?? {}
					return Stop
				}
				Err(_) => {
					Stdout.line!("") ?? {}
					return Stop
				}
			}
		}
	}
}

## The reason after n, for the model; Enter skips it.
reason! = || {
	Stdout.write!(ChatView.why_prompt) ?? {}
	match Stdin.line!() {
		Ok(line) => Deny(line.trim())
		Err(BadUtf8(_)) => Deny("")
		Err(Interrupted) => {
			_ = Signal.poll!()
			Stdout.line!("") ?? {}
			Stop
		}
		Err(_) => {
			Stdout.line!("") ?? {}
			Stop
		}
	}
}
