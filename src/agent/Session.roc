import ./Agent
import ./Prompt
import ./Tools
import ../llm/Chat
import ../llm/Llm
import ../llm/Models
import ../llm/Transport

## The API for user interfaces: connect, pick and load a model, ask. Progress
## comes as events, so an interface only reads input and prints.
Session :: [].{

	## The ports a session uses. `now!` gives the time as ISO 8601 UTC, `ms!`
	## milliseconds for durations; `sleep!` fails with `Interrupted` on Ctrl+C.
	## `save_model!` stores the preferred model.
	Ports : {
		client : Transport.Client,
		files : Tools.Files,
		now! : () => Str,
		ms! : () => U64,
		sleep! : U64 => Try({}, [Interrupted]),
		save_model! : Str => Try({}, [SaveFailed(Str)]),
	}

	## The ports plus the model in use.
	Deps : { ports : Ports, model : Models.Model }

	## While nido waits. For the server: `ServerDown` once, `StillDown` with the
	## seconds waited after each check, `ServerUp` once it answers. For a model:
	## `Loading` with its name and the seconds waited.
	WaitEvent : [ServerDown(Str), StillDown(U64), ServerUp, Loading(Str, U64)]

	## `Thinking` before each request, `Streamed` per event (with the reply
	## before it), `Replied` with what arrived, even if the stream broke off.
	Event : [Thinking, Streamed(Chat.Reply, Chat.Event), Replied(Chat.Reply), ToolCall(Chat.ToolCall)]

	## Tokens read and generated over all steps, and the context in use after the last.
	Usage : { generated : U64, generated_ms : F64, prompt : U64, prompt_ms : F64, context : U64 }

	## The system prompt with the current time. It stays the same for the
	## whole conversation, so the server can reuse its cache.
	new_history! : Deps => List(Chat.Message)
	new_history! = |deps| [Prompt.system_message((deps.ports.now!)())]

	## The server's models. While no server answers, check every second until
	## one does or Ctrl+C.
	connect! : Ports, (WaitEvent => {}) => Try(List(Models.Model), [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), Interrupted])
	connect! = |ports, on_event!| {
		var $down_since = Err(Up)
		while True {
			match Llm.list_models!(ports.client) {
				Ok(models) => {
					match $down_since {
						Ok(_) => on_event!(ServerUp)
						Err(Up) => {}
					}
					return Ok(models)
				}
				Err(Unreachable(url)) => {
					match $down_since {
						Ok(since) => on_event!(StillDown(((ports.ms!)() - since) // 1000))
						Err(Up) => {
							on_event!(ServerDown(url))
							$down_since = Ok((ports.ms!)())
						}
					}
					(ports.sleep!)(1000)?
				}
				Err(TransportErr(msg)) => return Err(TransportErr(msg))
				Err(BadStatus(code, body)) => return Err(BadStatus(code, body))
				Err(InvalidJson(msg)) => return Err(InvalidJson(msg))
				Err(Interrupted) => return Err(Interrupted)
			}
		}
	}

	## The preferred model if the server has it, whatever its status. Else the user picks.
	start : List(Models.Model), Try(Str, [Unset]) -> Try(Models.Model, [Pick])
	start = |models, preferred|
		match preferred {
			Ok(id) => Models.find(models, id).map_err(|_| Pick)
			Err(Unset) => Err(Pick)
		}

	## What the user typed in the picker: a listed number (from 1), nothing, or anything else.
	choice : List(Models.Model), Str -> [Chosen(Models.Model), Empty, Invalid]
	choice = |models, input| {
		text = input.trim()
		if text.is_empty() {
			return Empty
		}
		match U64.from_str(text) {
			Ok(n) if n >= 1 =>
				match models.get(n - 1) {
					Ok(m) => Chosen(m)
					Err(_) => Invalid
				}
			_ => Invalid
		}
	}

	## Load the model if needed, wait until it is loaded (checking every second),
	## then save it as the preferred model. Ctrl+C stops the waiting, not the load.
	use! : Ports, Models.Model, (WaitEvent => {}) => Try(Deps, [LoadFailed(Str), Unreachable(Str), TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), Interrupted])
	use! = |ports, model, on_event!| {
		requested = model.status == "unloaded"
		if requested {
			match Llm.load_model!(ports.client, model.id) {
				Ok({}) => {}
				# Loaded or loading meanwhile: the checks below see it.
				Err(BadStatus(400, _)) => {}
				Err(err) => return Err(err)
			}
		}

		started = (ports.ms!)()
		var $current = model
		var $requested = requested
		while True {
			match load_step($current, $requested) {
				Ready => {
					(ports.save_model!)(model.id) ?? {}
					return Ok({ ports, model: $current })
				}
				Failed => return Err(LoadFailed(model.name))
				Wait => {
					on_event!(Loading(model.name, ((ports.ms!)() - started) // 1000))
					(ports.sleep!)(1000)?
					models = Llm.list_models!(ports.client)?
					$current = Models.find(models, model.id) ? |_| LoadFailed(model.name)
					$requested = False
				}
			}
		}
	}

	## A load just `requested` may still show `unloaded` before the first check.
	load_step : Models.Model, Bool -> [Ready, Wait, Failed]
	load_step = |model, requested|
		match model.status {
			"loaded" => Ready
			"loading" => Wait
			_ => if (requested) Wait else Failed
		}

	models! : Ports => Try(List(Models.Model), [Unreachable(Str), TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), Interrupted])
	models! = |ports| Llm.list_models!(ports.client)

	## Run the agent loop for one prompt. Returns the history, the `ending`
	## (see `Agent.run!`) and the usage.
	ask! = |deps, messages, prompt, on_event!| {
		ports = {
			complete!: |history, tools| {
				on_event!(Thinking)
				result = Llm.stream!(
					deps.ports.client,
					{ model: deps.model.id, messages: history, tools },
					|before, event| on_event!(Streamed(before, event)),
				)
				on_event!(Replied(received(result)))
				result
			},
			on_tool_call!: |call| on_event!(ToolCall(call)),
			run_tool!: |call| Tools.run!(deps.ports.files, call),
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

m = |id, status| { id, name: id, status, context_size: Err(Unknown) }

expect Session.start([m("a", "loaded"), m("b", "unloaded")], Ok("b")) == Ok(m("b", "unloaded"))

expect Session.start([m("a", "loaded")], Ok("gone")) == Err(Pick)

expect Session.start([m("a", "loaded")], Err(Unset)) == Err(Pick)

expect Session.choice([m("a", "loaded"), m("b", "loaded")], " 2 ") == Chosen(m("b", "loaded"))

expect Session.choice([m("a", "loaded")], "") == Empty

expect Session.choice([m("a", "loaded")], "0") == Invalid

expect Session.choice([m("a", "loaded")], "2") == Invalid

expect Session.choice([m("a", "loaded")], "a") == Invalid

expect Session.load_step(m("a", "loaded"), False) == Ready

expect Session.load_step(m("a", "loading"), False) == Wait

expect Session.load_step(m("a", "unloaded"), True) == Wait

expect Session.load_step(m("a", "unloaded"), False) == Failed
