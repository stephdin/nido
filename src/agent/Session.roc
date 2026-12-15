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

	## Progress while answering: `Thinking` before each request, `Streamed`
	## for each event (with the reply before it), then `Replied` with what
	## arrived, even if the stream broke off.
	Event : [Thinking, Streamed(Chat.Reply, Chat.Event), Replied(Chat.Reply), ToolCall(Chat.ToolCall)]

	## Tokens read and generated over all steps of one prompt, and the
	## context in use after the last.
	Usage : { generated : U64, generated_ms : F64, prompt : U64, prompt_ms : F64, context : U64 }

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

	## Run the agent loop for one prompt. Returns the new history, whether
	## the model finished within the step limit, and the usage.
	ask! = |deps, messages, prompt, on_event!| {
		ports = {
			complete!: |history_so_far, tools| {
				on_event!(Thinking)
				result = Llm.stream!(
					deps.client,
					{ model: deps.model.id, messages: history_so_far, tools },
					|before, event| on_event!(Streamed(before, event)),
				)
				on_event!(Replied(received(result)))
				result
			},
			on_tool_call!: |call| on_event!(ToolCall(call)),
			run_tool!: |call| Tools.run!(deps.files, call),
		}
		done = Agent.run!(ports, messages.append(User(prompt)), Tools.definitions, Agent.max_steps)?
		Ok({ history: done.history, finished: done.finished, usage: usage(done.timings) })
	}

	## Add up the timings of each step. The context is the last step's.
	usage : List(Try(Chat.Timings, [NoTimings])) -> Try(Usage, [NoTimings])
	usage = |steps| {
		var $total = Err(NoTimings)
		for step in steps {
			match step {
				Ok(t) => {
					u = $total ?? { generated: 0, generated_ms: 0, prompt: 0, prompt_ms: 0, context: 0 }
					$total = Ok({
						generated: u.generated + t.generated,
						generated_ms: u.generated_ms + t.generated_ms,
						prompt: u.prompt + t.prompt,
						prompt_ms: u.prompt_ms + t.prompt_ms,
						context: t.cached + t.prompt + t.generated,
					})
				}
				Err(NoTimings) => {}
			}
		}
		$total
	}

	## What arrived of a streamed reply: all of it, the part before a break,
	## or nothing if the request failed.
	received = |result|
		match result {
			Ok({ reply, .. }) => reply
			Err(Broken(partial, _)) => partial
			Err(Interrupted(partial)) => partial
			Err(_) => Chat.empty
		}
}

partial = { content: "Hel", reasoning: "", tool_calls: [] }

expect Session.received(Ok({ reply: partial, timings: Err(NoTimings) })) == partial

expect Session.received(Err(Broken(partial, BadUtf8))) == partial

expect Session.received(Err(Interrupted(partial))) == partial

expect Session.received(Err(TransportErr("down"))) == Chat.empty

step = |cached, prompt, generated| Ok({ cached, prompt, prompt_ms: 100.0, generated, generated_ms: 1000.0 })

# Steps add up; the context is the last step's.
expect
	Session.usage([step(0, 1000, 50), Err(NoTimings), step(1050, 30, 200)])
		== Ok({ generated: 250, generated_ms: 2000.0, prompt: 1030, prompt_ms: 200.0, context: 1280 })

expect Session.usage([Err(NoTimings)]) == Err(NoTimings)
