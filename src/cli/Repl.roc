import pf.Signal
import ./Input
import ./Print
import ./Read
import ./Start
import ./State
import ./commands/ChooseTools
import ./commands/ConfigureSetup
import ./commands/ResumeSession
import ./commands/ShowContext
import ./commands/StartSession
import ./commands/SwitchModel
import ./commands/SwitchProvider
import ./views/ChatView
import ./views/ErrorView
import ./views/View
import ../agent/Session
import ../llm/Provider

## The `› ` loop: read a line, run a command or ask the model. A command takes
## the state and returns the next one, or the same when nothing changed.
Repl :: [].{

	## Start-up, then the loop until `/exit`, Ctrl+D or Ctrl+C.
	run! : State.World, ConfigureSetup.Ready, Start.Options => Try({}, _)
	run! = |world, given, options| {
		started =
			match Start.run!(world, given, options) {
				Ok(first) => first
				# Ctrl+C or Ctrl+D: leave quietly, on a new line.
				Err(Quit) => {
					Print.newline!()
					return Ok({})
				}
				Err(Failed) => return Err(Exit(1))
			}
		var $state = started
		while True {
			# A Ctrl+C left pending would interrupt the next read too.
			_ = Signal.poll!()
			line =
				match Read.line!(View.prompt) {
					Typed(typed) => typed
					Garbled => ""
					# Ctrl+C or Ctrl+D: leave quietly, on a new line.
					Interrupted | Closed => {
						Print.newline!()
						break
					}
				}
			$state =
				match Input.command(line) {
					Empty => $state
					Quit => break
					Help => show!(View.help, $state)
					New => StartSession.run!($state)
					Model => SwitchModel.run!(world, $state)
					Provider => SwitchProvider.run!(world, $state)
					Setup => ConfigureSetup.run!(world, $state)
					Tools => ChooseTools.run!(world, $state)
					Context => ShowContext.run!($state)
					Resume(which) => ResumeSession.run!(world, $state, which)
					Unknown(command) => show!(View.unknown_command(command), $state)
					Message(prompt) => ask!(world, $state, prompt)
				}
		}
		Ok({})
	}
}

## Print the block, keep the state.
show! : Str, State.State => State.State
show! = |text, state| {
	Print.block!(text)
	state
}

## A turn, unless the conversation is `Away`. A failed request keeps the old
## conversation.
ask! : State.World, State.State, Str => State.State
ask! = |world, state, prompt| {
	{ active, open, display, .. } = state
	{ provider, model, .. } = open.conversation
	if open.place == Away {
		return show!(View.not_here(Provider.label_of(provider), model), state)
	}

	print! = |event| Print.text!(ChatView.event(display.thinking, event))
	match Session.ask!(active, open.conversation, prompt, print!) {
		Ok({ conversation: next, ending, usage }) => {
			match ending {
				Answered => {}
				GaveUp => Print.error!(ChatView.stopped)
				Interrupted => Print.block!(ChatView.interrupted)
			}
			if display.statistics {
				Print.text!(ChatView.usage(usage, active.model.context_size))
			}
			State.save!(world, state, State.answered(state, next))
		}
		Err(err) => {
			Print.error!(ErrorView.error(err))
			state
		}
	}
}
