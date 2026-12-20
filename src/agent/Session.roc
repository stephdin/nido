import ./Agent
import ./Prompt
import ./Tools
import ../llm/Chat
import ../llm/Llm
import ../llm/Models
import ../llm/Transport

## The API for user interfaces: one conversation with the model in use.
## `Server` connects and loads models, `Input` reads what the user typed.
## Progress comes as events, so an interface only reads input and prints.
Session :: [].{

	## The ports a session uses, one per adapter. `client_for` makes a client
	## for another server URL. `approve!` shows a change and asks the user
	## (`AllowAlways`: for the rest of the session; `Deny` with the reason,
	## maybe empty; `Stop`: Ctrl+C).
	Ports : {
		client : Transport.Client,
		client_for : Str -> Transport.Client,
		files : Tools.Files,
		shell : Tools.Shell,
		clock : Clock,
		save : Save,
		approve! : Tools.Action => [Allow, AllowAlways, Deny(Str), Stop],
	}

	## `now!` gives the time as ISO 8601 UTC, `ms!` milliseconds for durations;
	## `sleep!` fails with `Interrupted` on Ctrl+C.
	Clock : {
		now! : () => Str,
		ms! : () => U64,
		sleep! : U64 => Try({}, [Interrupted]),
	}

	## Writes to `nido.conf`: the preferred model, the settings, the permissions.
	Save : {
		model! : Str => Try({}, [SaveFailed(Str)]),
		settings! : Settings => Try({}, [SaveFailed(Str)]),
		permissions! : Permissions => Try({}, [SaveFailed(Str)]),
	}

	## What `/setup` asks for.
	Settings : { url : Str, display : Display }

	## How answers show. `statistics` adds the usage line after an answer;
	## `Collapsed` shows the reasoning as one line that counts.
	Display : { statistics : Bool, thinking : [Full, Collapsed] }

	## What `/tools` asks for: per tool `Allow`, `Ask` or `Deny`.
	Permissions : Tools.Permissions

	## The ports plus the model in use.
	Active : { ports : Ports, model : Models.Model }

	## One conversation: the messages (the system prompt first), the tools the
	## user said "always" to, when it started (for the system prompt) and the
	## permissions, which decide the tools offered.
	Conversation : { messages : List(Chat.Message), allowed : List(Str), started : Str, permissions : Permissions }

	## What happened during a turn. A request was sent, streamed an event (with
	## the reply before it) and replied (with what arrived, even if the stream
	## broke off). A call started without asking, finished (with a note on how
	## it went), was refused (with the message for the model) or skipped after
	## a denied call. A command made progress or ended.
	AskEvent : [
		Requested,
		Streamed(Chat.Reply, Chat.Event, Thought),
		Replied(Chat.Reply),
		Started(Tools.Action),
		Finished(Tools.Action, Str),
		Refused(Chat.ToolCall, Str),
		Skipped(Chat.ToolCall),
		Command(Tools.CommandEvent),
	]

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
		started = (active.ports.clock.now!)()
		{ messages: [system_prompt(active, started, permissions)], allowed: [], started, permissions }
	}

	## The conversation with other permissions, from the next request on: the
	## system prompt is rebuilt, and "always" is forgotten, so the new
	## permissions apply as set.
	with_permissions : Active, Conversation, Permissions -> Conversation
	with_permissions = |active, conversation, permissions| {
		prompt = system_prompt(active, conversation.started, permissions)
		messages = [prompt].concat(conversation.messages.drop_first(1))
		{ ..conversation, messages, allowed: [], permissions }
	}

	## Run the agent loop for one prompt. Returns the conversation (more
	## messages, maybe more tools allowed), the `ending` (see `Agent.run!`) and
	## the usage.
	ask! = |active, conversation, prompt, on_event!| {
		started = (active.ports.clock.ms!)()
		ports = {
			complete!: |history, tools| {
				on_event!(Requested)
				result = Llm.stream!(
					active.ports.client,
					{ model: active.model.id, messages: history, tools },
					{ tokens: 0, since: Err(NotYet) },
					|counted, before, event| {
						now = (active.ports.clock.ms!)()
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

		turn = { history: conversation.messages.append(User(prompt)), timings: [], allowed: conversation.allowed }
		done = Agent.run!(ports, turn, conversation.permissions)?
		next = { ..conversation, messages: done.turn.history, allowed: done.turn.allowed }
		Ok({ conversation: next, ending: done.ending, usage: usage(done.turn.timings, (active.ports.clock.ms!)() - started) })
	}
}

## The system prompt; it names the shell only if commands may run.
system_prompt : Active, Str, Permissions -> Chat.Message
system_prompt = |active, started, permissions| {
	shell = if (Tools.permission(permissions, "run_command") == Deny) Err(NoCommands) else Ok(active.ports.shell.name)
	Prompt.system_message(started, shell)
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
