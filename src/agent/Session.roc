import ./Agent
import ./Prompt
import ./Tools
import ../llm/Chat
import ../llm/Llm
import ../llm/Models
import ../llm/Transport

## The API for user interfaces: one conversation with the model in use
## (`Server` connects and loads models). Progress comes as events to print.
Session :: [].{

	## The ports a session uses, one per adapter. `endpoint` is where requests go;
	## `client_for` makes a client for another server URL; `approve!` asks the user
	## about a change (`Stop`: Ctrl+C).
	Ports : {
		endpoint : Llm.Endpoint,
		client_for : Str -> Transport.Client,
		files : Tools.Files,
		shell : Tools.Shell,
		clock : Clock,
		project : Project,
		approve! : Tools.Action => Tools.Approval,
	}

	## `now!` gives the time as ISO 8601 UTC, `ms!` milliseconds for durations;
	## `sleep!` fails with `Interrupted` on Ctrl+C.
	Clock : {
		now! : () => Str,
		ms! : () => U64,
		sleep! : U64 => Try({}, [Interrupted]),
	}

	## The project a session runs in: the folder shown in the prompt and its OS.
	Project : { folder : Str, os : Str }

	## What `/tools` asks for: per tool `Allow`, `Ask` or `Deny`.
	Permissions : Tools.Permissions

	## The ports plus the model in use.
	Active : { ports : Ports, model : Models.Model }

	## The messages (the system prompt first), the tools the user said "always"
	## to, the paths read, the start time (for the system prompt), the permissions
	## and the fitted project instructions.
	Conversation : {
		messages : List(Chat.Message),
		allowed : List(Str),
		read : List(Str),
		started : Str,
		permissions : Permissions,
		instructions : Try(Prompt.Instructions, [Missing]),
	}

	## What happened during a turn. `Streamed` has the reply before the event,
	## `Replied` what arrived, even if the stream broke off; see `Agent.ToolEvent`.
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
	Usage : {
		generated : U64,
		generated_ms : F64,
		prompt : U64,
		prompt_ms : F64,
		context : U64,
		ms : U64,
	}

	## A new conversation, starting now. Its system prompt stays the same until
	## the permissions change, so the server can reuse its cache.
	new_conversation! : Active, Permissions => Conversation
	new_conversation! = |active, permissions| {
		started = (active.ports.clock.now!)()
		instructions =
			match (active.ports.files.read_file!)("AGENTS.md") {
				Ok(text) => Prompt.fit_instructions(text)
				Err(_) => Err(Missing)
			}
		{
			messages: [system_prompt(active, started, permissions, instructions)],
			allowed: [],
			read: [],
			started,
			permissions,
			instructions,
		}
	}

	## The conversation with other permissions, from the next request on: a new
	## system prompt, and "always" forgotten so they apply as set. Read paths stay.
	with_permissions : Active, Conversation, Permissions -> Conversation
	with_permissions = |active, conversation, permissions| {
		prompt = system_prompt(active, conversation.started, permissions, conversation.instructions)
		messages = [prompt].concat(conversation.messages.drop_first(1))
		{ ..conversation, messages, allowed: [], permissions }
	}

	## Run the agent loop for one prompt: the conversation after it, how it
	## ended and the usage.
	ask! = |active, conversation, prompt, on_event!| {
		started = (active.ports.clock.ms!)()
		turn = {
			history: conversation.messages.append(User(prompt)),
			timings: [],
			allowed: conversation.allowed,
			read: conversation.read,
		}
		done = Agent.run!(agent_ports(active, on_event!), turn, conversation.permissions)?
		next = {
			..conversation,
			messages: done.turn.history,
			allowed: done.turn.allowed,
			read: done.turn.read,
		}
		ms = (active.ports.clock.ms!)() - started
		Ok({ conversation: next, ending: done.ending, usage: usage(done.turn.timings, ms) })
	}

	## The current system prompt: the conversation's first `System` message.
	prompt_text : List(Chat.Message) -> Try(Str, [Missing])
	prompt_text = |messages| {
		var $prompt = Err(Missing)
		var $found = False
		for message in messages {
			if !$found {
				match message {
					System(text) => {
						$prompt = Ok(text)
						$found = True
					}
					_ => {}
				}
			}
		}
		$prompt
	}
}

## The loop's ports, built from the session's; each event goes to `on_event!`.
## Unannotated: an `Agent.Ports` return annotation fails to unify the wider
## `on_tool!` (`roc-0.1.md`); the call in `ask!` widens it instead.
agent_ports = |active, on_event!| {
	complete! = |history, tools| {
		on_event!(Requested)
		result = Llm.stream!(
			active.ports.endpoint,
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
	}
	{
		complete!,
		prepare!: |call, read| Tools.prepare!(active.ports.files, call, read),
		approve!: active.ports.approve!,
		perform!: |action| {
			on_command! = |event| on_event!(Command(event))
			Tools.perform!(active.ports.files, active.ports.shell, action, on_command!)
		},
		on_tool!: |event| on_event!(event),
	}
}

## The system prompt; it names the shell only if commands may run.
system_prompt : Active, Str, Permissions, Try(Prompt.Instructions, [Missing]) -> Chat.Message
system_prompt = |active, started, permissions, instructions| {
	shell =
		if Tools.permission(permissions, "run_command") == Deny {
			Err(NoCommands)
		} else {
			Ok(active.ports.shell.name)
		}
	Prompt.system_message({
		now: started,
		os: active.ports.project.os,
		folder: active.ports.project.folder,
		shell,
		instructions,
	})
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
				so_far = $total ?? {
					generated: 0,
					generated_ms: 0,
					prompt: 0,
					prompt_ms: 0,
					context: 0,
					ms,
				}
				$total = Ok({
					generated: so_far.generated + t.generated,
					generated_ms: so_far.generated_ms + t.generated_ms,
					prompt: so_far.prompt + t.prompt,
					prompt_ms: so_far.prompt_ms + t.prompt_ms,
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

expect Session.prompt_text([System("Be brief."), User("hi")]) == Ok("Be brief.")

expect Session.prompt_text([User("hi"), System("late"), System("later")]) == Ok("late")

expect Session.prompt_text([User("hi")]) == Err(Missing)

expect Session.prompt_text([]) == Err(Missing)
