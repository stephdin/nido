import ./Agent
import ./Prompt
import ./Tools
import ../llm/Chat
import ../llm/Llm
import ../llm/Models
import ../llm/Transport

## What a user interface can do with nido: connect, ask, list models. It
## wires the llm client and the tools into the agent loop and reports
## progress as events, so the interface only reads input and prints.
Session :: [].{

	## The ports a session uses. `now!` gives the current time as ISO 8601 UTC.
	Ports : { client : Transport.Client, files : Tools.Files, now! : () => Str }

	## Everything a session needs: the ports and the model in use.
	Deps : { client : Transport.Client, files : Tools.Files, now! : () => Str, model : Models.Model }

	## Progress while answering. `Thinking` comes before each request, then a
	## `Delta` for each streamed piece (with the reply before it), then
	## `Replied` with what arrived, even if the stream broke off.
	Event : [Thinking, Delta(Chat.Reply, Chat.Delta), Replied(Chat.Reply), ToolCall(Chat.ToolCall)]

	## The history a new conversation starts with: the system prompt, with
	## the current time. It stays the same for the whole conversation, so the
	## server can reuse its cache of the prompt.
	new_history! : Deps => List(Chat.Message)
	new_history! = |deps| [Prompt.system_message((deps.now!)())]

	## Pick the loaded model on the server behind `ports.client`.
	connect! : Ports => Try(Deps, [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), NoneLoaded])
	connect! = |ports| {
		models = Llm.list_models!(ports.client)?
		model = Models.first_loaded(models)?
		Ok({ client: ports.client, files: ports.files, now!: ports.now!, model })
	}

	## The models the server offers.
	models! : Deps => Try(List(Models.Model), [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str)])
	models! = |deps| Llm.list_models!(deps.client)

	## Run the agent loop for one prompt. Returns the new history and whether
	## the model finished within the step limit.
	ask! = |deps, messages, prompt, on_event!| {
		ports = {
			complete!: |history_so_far, tools| {
				on_event!(Thinking)
				result = Llm.stream!(
					deps.client,
					{ model: deps.model.id, messages: history_so_far, tools },
					|before, delta| on_event!(Delta(before, delta)),
				)
				on_event!(Replied(received(result)))
				result
			},
			on_tool_call!: |call| on_event!(ToolCall(call)),
			run_tool!: |call| Tools.run!(deps.files, call),
		}
		Agent.run!(ports, messages.append(User(prompt)), Tools.definitions, Agent.max_steps)
	}

	## What arrived of a streamed reply: all of it, the part before a break,
	## or nothing if the request failed.
	received = |result|
		match result {
			Ok(reply) => reply
			Err(Broken(partial, _)) => partial
			Err(_) => Chat.empty
		}
}

partial = { content: "Hel", reasoning: "", tool_calls: [] }

expect Session.received(Ok(partial)) == partial

expect Session.received(Err(Broken(partial, Interrupted))) == partial

expect Session.received(Err(TransportErr("down"))) == Chat.empty
