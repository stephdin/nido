import ../Print
import ../State
import ../views/View
import ../../agent/Session
import ../../agent/Tools

## `/context`: what the model is given.
ShowContext :: [].{

	## Prints it; nothing changes and nothing is sent.
	run! : State.State => State.State
	run! = |state| {
		{ messages, permissions, .. } = state.open.conversation
		Print.block!(
			View.context({
				prompt: Session.prompt_text(messages) ?? "",
				tools: Tools.offered(permissions).map(|tool| tool.name),
				messages,
			}),
		)
		state
	}
}
