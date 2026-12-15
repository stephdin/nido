import ./Agent
import ./Prompt
import ./Tools
import ../llm/Chat
import ../llm/Llm
import ../llm/Models
import ../llm/Transport

## The API for user interfaces: connect, ask, list models. Progress comes as
## events, so an interface only reads input and prints.
Session :: [].{

	## The ports a session uses. `now!` gives the time as ISO 8601 UTC.
	Ports : { client : Transport.Client, files : Tools.Files, now! : () => Str }

	## The ports plus the model in use.
	Deps : { client : Transport.Client, files : Tools.Files, now! : () => Str, model : Models.Model }

	## `Thinking` before each request, `Streamed` per event (with the reply
	## before it), `Replied` with what arrived, even if the stream broke off.
	Event : [Thinking, Streamed(Chat.Reply, Chat.Event), Replied(Chat.Reply), ToolCall(Chat.ToolCall)]

	## Tokens read and generated over all steps, and the context in use after the last.
	Usage : { generated : U64, generated_ms : F64, prompt : U64, prompt_ms : F64, context : U64 }

	## The system prompt with the current time. It stays the same for the
	## whole conversation, so the server can reuse its cache.
	new_history! : Deps => List(Chat.Message)
	new_history! = |deps| [Prompt.system_message((deps.now!)())]

	## Pick the loaded model.
	connect! : Ports => Try(Deps, [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), NoneLoaded])
	connect! = |ports| {
		models = Llm.list_models!(ports.client)?
		model = Models.first_loaded(models)?
		Ok({ client: ports.client, files: ports.files, now!: ports.now!, model })
	}

	models! : Deps => Try(List(Models.Model), [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str)])
	models! = |deps| Llm.list_models!(deps.client)

	## Run the agent loop for one prompt. Returns the history, the `ending`
	## (see `Agent.run!`) and the usage.
	ask! = |deps, messages, prompt, on_event!| {
		ports = {
			complete!: |history, tools| {
				on_event!(Thinking)
				result = Llm.stream!(
					deps.client,
					{ model: deps.model.id, messages: history, tools },
					|before, event| on_event!(Streamed(before, event)),
				)
				on_event!(Replied(received(result)))
				result
			},
			on_tool_call!: |call| on_event!(ToolCall(call)),
			run_tool!: |call| Tools.run!(deps.files, call),
		}

		done = Agent.run!(ports, messages.append(User(prompt)), Tools.definitions, Agent.max_steps)?
		Ok({ history: done.history, ending: done.ending, usage: usage(done.timings) })
	}

	## The timings of all steps added up. The context is the last step's.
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

	## What arrived of a reply: all of it, the part before a break, or nothing.
	received = |result|
		match result {
			Ok({ reply, .. }) => reply
			Err(Broken(partial, _)) => partial
			Err(_) => Chat.empty
		}
}

# Tests

partial = { content: "Hel", reasoning: "", tool_calls: [] }

step = |cached, prompt, generated| Ok({ cached, prompt, prompt_ms: 100.0, generated, generated_ms: 1000.0 })

expect Session.received(Ok({ reply: partial, timings: Err(NoTimings), interrupted: True })) == partial

expect Session.received(Err(Broken(partial, BadUtf8))) == partial

expect Session.received(Err(TransportErr("down"))) == Chat.empty

expect
	Session.usage([step(0, 1000, 50), Err(NoTimings), step(1050, 30, 200)])
		== Ok({ generated: 250, generated_ms: 2000.0, prompt: 1030, prompt_ms: 200.0, context: 1280 })

expect Session.usage([Err(NoTimings)]) == Err(NoTimings)
