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

	## The ports a session uses. `client_for` makes a client for another server URL.
	## `now!` gives the time as ISO 8601 UTC, `ms!` milliseconds for durations;
	## `sleep!` fails with `Interrupted` on Ctrl+C. The `save_*!` write `nido.conf`.
	## `approve!` shows a change and asks the user (`AllowAlways`: for the rest
	## of the session; `Deny` with the reason, maybe empty; `Stop`: Ctrl+C).
	Ports : {
		client : Transport.Client,
		client_for : Str -> Transport.Client,
		files : Tools.Files,
		shell : Tools.Shell,
		now! : () => Str,
		ms! : () => U64,
		sleep! : U64 => Try({}, [Interrupted]),
		save_model! : Str => Try({}, [SaveFailed(Str)]),
		save_settings! : Settings => Try({}, [SaveFailed(Str)]),
		save_permissions! : Permissions => Try({}, [SaveFailed(Str)]),
		approve! : Tools.Action => [Allow, AllowAlways, Deny(Str), Stop],
	}

	## What `/setup` asks for. `statistics` shows the usage line after an answer.
	Settings : { url : Str, statistics : Bool, thinking : [Full, Collapsed] }

	## What `/tools` asks for: per tool `Allow`, `Ask` or `Deny`.
	Permissions : Tools.Permissions

	## The ports plus the model in use.
	Active : { ports : Ports, model : Models.Model }

	## One conversation: the messages (the system prompt first), the tools the
	## user said "always" to, when it started (for the system prompt) and the
	## permissions, which decide the tools offered.
	Conversation : { messages : List(Chat.Message), allowed : List(Str), started : Str, permissions : Permissions }

	## Waiting for the server (`ServerDown`, then `StillDown` after each check, then
	## `ServerUp`) or for a model (`Loading`). The numbers are seconds waited.
	WaitEvent : [ServerDown(Str), StillDown(U64), ServerUp, Loading(Str, U64)]

	## `Thinking` before each request, `Streamed` per event (with the reply
	## before it), `Replied` with what arrived, even if the stream broke off.
	## `Ran` for a call run without asking, `Refused` (with the message for the
	## model) for one that can't run, `Skipped` for one after a denied call.
	## `Performed` after a call ran, with a note on how it went. `Command`
	## while a command runs and when it ends.
	AskEvent : [Thinking, Streamed(Chat.Reply, Chat.Event, Thought), Replied(Chat.Reply), Ran(Tools.Action), Performed(Tools.Action, Str), Refused(Chat.ToolCall, Str), Skipped(Chat.ToolCall), Command(Tools.CommandEvent)]

	## A step's reasoning so far: pieces received (about one token each) and
	## milliseconds since the first.
	Thought : { tokens : U64, ms : U64 }

	## Tokens read and generated over all steps, the context in use after the
	## last, and how long the whole turn took (`ms`).
	Usage : { generated : U64, generated_ms : F64, prompt : U64, prompt_ms : F64, context : U64, ms : U64 }

	## A new conversation, starting now. Its system prompt stays the same until
	## the permissions change, so the server can reuse its cache.
	new_conversation! : Active, Permissions => Conversation
	new_conversation! = |active, permissions| {
		started = (active.ports.now!)()
		{ messages: [system_prompt(active, started, permissions)], allowed: [], started, permissions }
	}

	## The conversation with other permissions, from the next request on: the
	## system prompt is rebuilt, and "always" is forgotten, so the new
	## permissions apply as set.
	with_permissions : Active, Conversation, Permissions -> Conversation
	with_permissions = |active, conversation, permissions| {
		rest = conversation.messages.drop_first(1)
		{ ..conversation, messages: [system_prompt(active, conversation.started, permissions)].concat(rest), allowed: [], permissions }
	}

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
				# One by one: `Err(other)` would still include `Unreachable`.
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

	## A server URL as typed, with the gaps filled: `127.0.0.1:9931` →
	## `http://127.0.0.1:9931/v1`. A URL with a path stays as it is.
	server_url : Str -> Str
	server_url = |input| {
		text = input.trim()
		url = if (text.contains("://")) text else "http://${text}"
		host_and_path = (Str.split_on(url, "://").get(1) ?? "").drop_suffix("/")
		has_path = host_and_path.contains("/")
		if (has_path) url else "${url.drop_suffix("/")}/v1"
	}

	## What the user typed at a numbered list: a listed number (from 1), nothing, or anything else.
	choice : List(item), Str -> [Chosen(item), Empty, Invalid]
	choice = |items, input| {
		text = input.trim()
		if text.is_empty() {
			return Empty
		}
		match U64.from_str(text) {
			Ok(n) if n >= 1 =>
				match items.get(n - 1) {
					Ok(m) => Chosen(m)
					Err(_) => Invalid
				}
			_ => Invalid
		}
	}

	## What the user typed at an approval question.
	answer : Str -> [Yes, No, Always, Invalid]
	answer = |input|
		match input.trim().with_ascii_lowercased() {
			"y" | "yes" => Yes
			"n" | "no" => No
			"a" | "always" => Always
			_ => Invalid
		}

	## Load the model if needed, wait until it is loaded (checking every second),
	## then save it as the preferred model. Ctrl+C stops the waiting, not the load.
	select! : Ports, Models.Model, (WaitEvent => {}) => Try(Active, [LoadFailed(Str), Unreachable(Str), TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), Interrupted])
	select! = |ports, model, on_event!| {
		requested =
			match model.status {
				Unloaded => True
				_ => False
			}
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

	models! : Ports => Try(List(Models.Model), [Unreachable(Str), TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), Interrupted])
	models! = |ports| Llm.list_models!(ports.client)

	## Run the agent loop for one prompt. Returns the conversation (more
	## messages, maybe more tools allowed), the `ending` (see `Agent.run!`) and
	## the usage.
	ask! = |active, conversation, prompt, on_event!| {
		started = (active.ports.ms!)()
		ports = {
			complete!: |history, tools| {
				on_event!(Thinking)
				result = Llm.stream!(
					active.ports.client,
					{ model: active.model.id, messages: history, tools },
					{ tokens: 0, since: Err(NotYet) },
					|counted, before, event| {
						now = (active.ports.ms!)()
						next = count(counted, event.delta, now)
						on_event!(Streamed(before, event, thought(next, now)))
						next
					},
				)
				on_event!(Replied(received(result)))
				result
			},
			prepare!: |call| Tools.prepare!(active.ports.files, call),
			approve!: active.ports.approve!,
			perform!: |action| Tools.perform!(active.ports.files, active.ports.shell, action, |event| on_event!(Command(event))),
			on_tool!: |event| on_event!(event),
		}

		done = Agent.run!(ports, conversation.messages.append(User(prompt)), conversation.permissions, Agent.max_steps, conversation.allowed)?
		Ok({ conversation: { ..conversation, messages: done.history, allowed: done.allowed }, ending: done.ending, usage: usage(done.timings, (active.ports.ms!)() - started) })
	}
}

## The system prompt; it names the shell only if commands may run.
system_prompt : Active, Str, Permissions -> Chat.Message
system_prompt = |active, started, permissions| {
	shell = if (Tools.permission(permissions, "run_command") == Deny) Err(NoCommands) else Ok(active.ports.shell.name)
	Prompt.system_message(started, shell)
}

## A load just `requested` may still show `unloaded` before the first check.
load_step : Models.Model, Bool -> [Ready, Wait, Failed]
load_step = |model, requested|
	match model.status {
		Loaded => Ready
		Loading => Wait
		_ => if (requested) Wait else Failed
	}

## A step's reasoning pieces so far, and when the first arrived.
Counted : { tokens : U64, since : Try(U64, [NotYet]) }

## Counts a delta with reasoning; the time starts with the first.
count : Counted, Chat.Delta, U64 -> Counted
count = |counted, delta, now|
	if delta.reasoning.is_empty() {
		counted
	} else {
		{ tokens: counted.tokens + 1, since: Ok(counted.since ?? now) }
	}

thought : Counted, U64 -> Thought
thought = |counted, now|
	match counted.since {
		Ok(since) => { tokens: counted.tokens, ms: now - since }
		Err(NotYet) => { tokens: counted.tokens, ms: 0 }
	}

## The timings of all steps added up, and the turn's time. The context is the last step's.
usage : List(Try(Chat.Timings, [NoTimings])), U64 -> Try(Usage, [NoTimings])
usage = |steps, ms| {
	var $total = Err(NoTimings)
	for step in steps {
		match step {
			Ok(t) => {
				u = $total ?? { generated: 0, generated_ms: 0, prompt: 0, prompt_ms: 0, context: 0, ms }
				$total = Ok({
					generated: u.generated + t.generated,
					generated_ms: u.generated_ms + t.generated_ms,
					prompt: u.prompt + t.prompt,
					prompt_ms: u.prompt_ms + t.prompt_ms,
					context: t.cached + t.prompt + t.generated,
					ms,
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

# Tests

partial = { content: "Hel", reasoning: "", tool_calls: [] }

step = |cached, prompt, generated| Ok({ cached, prompt, prompt_ms: 100.0, generated, generated_ms: 1000.0 })

expect received(Ok({ reply: partial, timings: Err(NoTimings), interrupted: True })) == partial

expect received(Err(Broken(partial, BadUtf8))) == partial

expect received(Err(TransportErr("down"))) == Chat.empty

expect
	usage([step(0, 1000, 50), Err(NoTimings), step(1050, 30, 200)], 4200)
		== Ok({ generated: 250, generated_ms: 2000.0, prompt: 1030, prompt_ms: 200.0, context: 1280, ms: 4200 })

expect usage([Err(NoTimings)], 10) == Err(NoTimings)

# A delta with only reasoning.
reasoning = |text| { content: "", reasoning: text, tool_calls: [] }

expect count({ tokens: 0, since: Err(NotYet) }, reasoning("Hm"), 500) == { tokens: 1, since: Ok(500) }

expect count({ tokens: 1, since: Ok(500) }, reasoning(" ok"), 900) == { tokens: 2, since: Ok(500) }

expect count({ tokens: 2, since: Ok(500) }, { content: "Hi", reasoning: "", tool_calls: [] }, 950) == { tokens: 2, since: Ok(500) }

expect thought({ tokens: 2, since: Ok(500) }, 2600) == { tokens: 2, ms: 2100 }

expect thought({ tokens: 0, since: Err(NotYet) }, 2600) == { tokens: 0, ms: 0 }

expect Session.server_url("127.0.0.1:9931") == "http://127.0.0.1:9931/v1"

expect Session.server_url(" http://host:9931/ ") == "http://host:9931/v1"

expect Session.server_url("https://example.com/api/v1") == "https://example.com/api/v1"

expect Session.server_url("http://192.168.2.153:9931/v1") == "http://192.168.2.153:9931/v1"

m = |id, status| { id, name: id, status, context_size: Err(Unknown) }

expect Session.start([m("a", Loaded), m("b", Unloaded)], Ok("b")) == Ok(m("b", Unloaded))

expect Session.start([m("a", Loaded)], Ok("gone")) == Err(Pick)

expect Session.start([m("a", Loaded)], Err(Unset)) == Err(Pick)

expect Session.choice([m("a", Loaded), m("b", Loaded)], " 2 ") == Chosen(m("b", Loaded))

expect Session.choice([m("a", Loaded)], "") == Empty

expect Session.choice([m("a", Loaded)], "0") == Invalid

expect Session.choice([m("a", Loaded)], "2") == Invalid

expect Session.choice([m("a", Loaded)], "a") == Invalid

expect Session.answer(" Y ") == Yes

expect Session.answer("no") == No

expect Session.answer("") == Invalid

expect Session.answer("a") == Always

expect Session.answer("x") == Invalid

expect load_step(m("a", Loaded), False) == Ready

expect load_step(m("a", Loading), False) == Wait

expect load_step(m("a", Unloaded), True) == Wait

expect load_step(m("a", Unloaded), False) == Failed
