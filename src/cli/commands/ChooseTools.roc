import ../Pick
import ../Print
import ../State
import ../views/ErrorView
import ../views/ListView
import ../views/View
import ../../agent/Session
import ../../agent/Tools

## `/tools`: what the model may do.
ChooseTools :: [].{

	## The permission of each tool in turn, then saved. They apply even if saving
	## fails.
	run! : State.World, State.State => State.State
	run! = |world, state| {
		Print.newline!()
		Print.line!(View.tools_title)
		answered =
			match ask_permissions!(state.open.conversation.permissions) {
				Ok(p) => p
				Err(Cancelled) => {
					# Ctrl+C or Ctrl+D leave the cursor after the prompt.
					Print.newline!()
					Print.block!(View.tools_unchanged)
					return state
				}
			}
		match (world.config.permissions!)(answered) {
			Ok({}) => Print.block!(View.tools_saved)
			Err(SaveFailed(msg)) => Print.error!(ErrorView.error(SaveFailed(msg)))
		}
		State.save!(world, state, State.permitted(state, answered))
	}
}

ask_permissions! : Session.Permissions => Try(Session.Permissions, [Cancelled])
ask_permissions! = |current| {
	var $answered = []
	for tool in Tools.all {
		now = Tools.permission(current, tool.name)
		permission = Pick.option!(ListView.permission_options(tool), now, ListView.tools_prompt)?
		$answered = $answered.append({ tool: tool.name, permission })
	}
	Ok($answered)
}
