import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./Ansi
import ./View
import ../agent/Agent
import ../agent/Prompt
import ../agent/Tools
import ../llm/Chat
import ../llm/Llm
import ../llm/Models
import ../llm/Transport

## The `> ` loop: read a line, run a command or ask the model.
Repl :: [].{
	Session : { client : Transport.Client, model : Models.Model, files : Tools.Files }

	run! : Session => Try({}, _)
	run! = |session| {
		var $messages = [Prompt.system_message]
		while True {
			Stdout.write!("> ")?
			match Stdin.line!().map_ok(Str.trim) {
				Ok("/exit") | Err(EndOfInput) => {
					break
				}
				Ok("/models") => {
					show_models!(session)?
				}
				Ok("") => {}
				Ok(prompt) => {
					$messages = ask!(session, $messages, prompt)?
				}
				Err(err) => {
					return Err(err)
				}
			}
		}
		Ok({})
	}
}

## Run the agent loop for one prompt and print each step. Returns the new
## history, which stays unchanged if a request failed.
ask! : Repl.Session, List(Chat.Message), Str => Try(List(Chat.Message), _)
ask! = |session, messages, prompt| {
	ports = {
		complete!: |history, tools| {
			Stdout.write!(View.thinking) ?? {}
			result = Llm.stream!(
				session.client,
				{ model: session.model.id, messages: history, tools },
				|before, delta| Stdout.write!(View.delta(before, delta)) ?? {},
			)
			received =
				match result {
					Ok(reply) => reply
					Err(Broken(partial, _)) => partial
					Err(_) => Chat.empty
				}
			Stdout.write!(View.finish(received)) ?? {}
			result
		},
		on_tool_call!: |call| Stdout.line!(View.tool_call(call)) ?? {},
		run_tool!: |call| Tools.run!(session.files, call),
	}
	match Agent.run!(ports, messages.append(User(prompt)), Tools.definitions, Agent.max_steps) {
		Ok({ history, finished }) => {
			if !finished {
				Stderr.line!(View.stopped)?
			}
			Ok(history)
		}
		Err(err) => {
			Stderr.line!(View.error(err))?
			Ok(messages)
		}
	}
}

show_models! = |session| {
	match Llm.list_models!(session.client) {
		Ok(list) => Stdout.line!(View.models(session.client.base_url, list, session.model.id))
		Err(err) => Stderr.line!(View.error(err))
	}
}
