import ./Tool
import ./Tools
import ../llm/Chat
import ../llm/Llm

## The agent loop: ask the model, run the tools it calls, send the results
## back, and repeat until it answers without tool calls.
Agent :: [].{

	## How many steps with tool calls one turn may run.
	max_steps : U64
	max_steps = 128

	## What the loop needs. `complete!` sends the history and streams the reply;
	## `prepare!` checks a call, `approve!` asks the user and `perform!` runs it;
	## `on_tool!` reports what happened to each call.
	Ports : {
		complete! : List(Chat.Message), Str => Try(Llm.Completed, Llm.StreamErr),
		prepare! : Chat.ToolCall, List(Str) => Try(Tools.Action, Str),
		approve! : Tools.Action => Tools.Approval,
		perform! : Tools.Action => Try(Tools.Done, [Stopped(Str)]),
		on_tool! : ToolEvent => {},
	}

	## What happened to a call. `Finished` has a note on how it went, `Refused` the
	## message for the model; `Skipped` follows a denied call.
	ToolEvent : [
		Started(Tools.Action),
		Finished(Tools.Action, Str),
		Refused(Chat.ToolCall, Str),
		Skipped(Chat.ToolCall),
	]

	## A turn so far: the history, the timings of each step, the tools the
	## user said "always" to, and the paths read so far.
	Turn : {
		history : List(Chat.Message),
		timings : List(Try(Chat.Timings, [NoTimings])),
		allowed : List(Str),
		read : List(Str),
	}

	## `GaveUp`: past the step limit. `Interrupted`: Ctrl+C, also at an approval question.
	Ending : [Answered, GaveUp, Interrupted]

	## Run the loop from `turn` until the model answers, gives up or is interrupted.
	run! : Ports, Turn, Tools.Permissions => Try({ turn : Turn, ending : Ending }, Llm.StreamErr)
	run! = |ports, turn, permissions| {
		tools = Tools.definitions(permissions)
		var $turn = turn
		var $step = 0.U64
		while True {
			completed = (ports.complete!)($turn.history, tools)?
			if completed.interrupted {
				cut = added($turn, [interrupted(completed.reply)])
				return Ok({ turn: cut, ending: Interrupted })
			}

			reply = completed.reply
			message = Assistant({ content: reply.content, tool_calls: reply.tool_calls })
			$turn = added($turn, [message])
			$turn = { ..$turn, timings: $turn.timings.append(completed.timings) }

			match decide(reply, $step, max_steps) {
				Answer => {
					return Ok({ turn: $turn, ending: Answered })
				}
				RunTools(calls) => {
					ran = run_tools!(ports, permissions, $turn.allowed, $turn.read, calls)
					$turn = added($turn, ran.messages)
					$turn = { ..$turn, allowed: ran.allowed, read: ran.read }
					if ran.stopped {
						return Ok({ turn: $turn, ending: Interrupted })
					}
				}
				StepLimit(calls) => {
					$turn = added($turn, past_limit(calls))
				}
				GiveUp(calls) => {
					return Ok({ turn: added($turn, past_limit(calls)), ending: GaveUp })
				}
			}
			$step = $step + 1
		}
	}
}

## The turn with more messages.
added : Turn, List(Chat.Message) -> Turn
added = |turn, messages| { ..turn, history: turn.history.concat(messages) }

## The calls of one step, handled in order: what they add to the history, the
## tools allowed from now on, the paths read, and whether Ctrl+C ended the turn.
Ran : {
	messages : List(Chat.Message),
	allowed : List(Str),
	read : List(Str),
	stopped : Bool,
}

run_tools! : Ports, Tools.Permissions, List(Str), List(Str), Calls => Ran
run_tools! = |ports, permissions, allowed, read, calls| {
	# After a denial or Ctrl+C, the remaining calls are not run.
	var $messages = []
	var $allowed = allowed
	var $read = read
	var $state = Running
	for call in calls {
		handled =
			match $state {
				Running => handle!(ports, permissions, $allowed, $read, call)
				AfterDenial => {
					(ports.on_tool!)(Skipped(call))
					{ content: not_run_denied, next: Denied, read: Err(NotRead) }
				}
				AfterStop => { content: not_run_stopped, next: Stopped, read: Err(NotRead) }
			}
		$messages = $messages.append(Tool({ call_id: call.id, content: handled.content }))
		$read = remember($read, handled.read)
		match handled.next {
			Continue => {}
			AllowAlways(tool) => {
				$allowed = $allowed.append(tool)
			}
			Denied => {
				$state = AfterDenial
			}
			Stopped => {
				$state = AfterStop
			}
		}
	}
	{ messages: $messages, allowed: $allowed, read: $read, stopped: $state == AfterStop }
}

## Add a successful read path to the remembered paths.
remember : List(Str), Try(Str, [NotRead]) -> List(Str)
remember = |read, path|
	match path {
		Ok(seen) =>
			if read.contains(seen) {
				read
			} else {
				read.append(seen)
			}
		Err(NotRead) => read
	}

## One call handled: the result for the model, what follows for the calls after
## it, and the path read if the call successfully read a file.
Handled : {
	content : Str,
	next : Next,
	read : Try(Str, [NotRead]),
}

## `AllowAlways`: the user allowed that tool for the session.
Next : [Continue, AllowAlways(Str), Denied, Stopped]

## One tool call: check it, ask the user if it changes something, run it.
handle! : Ports, Tools.Permissions, List(Str), List(Str), Chat.ToolCall => Handled
handle! = |ports, permissions, allowed, read, call| {
	permission = Tools.permission(permissions, call.name)
	if permission == Deny {
		(ports.on_tool!)(Refused(call, turned_off))
		return { content: turned_off, next: Continue, read: Err(NotRead) }
	}
	match (ports.prepare!)(call, read) {
		Err(message) => {
			(ports.on_tool!)(Refused(call, message))
			{ content: message, next: Continue, read: Err(NotRead) }
		}
		Ok(action) if needs_asking(permission, allowed, Tools.name(action)) =>
			match (ports.approve!)(action) {
				Allow => perform!(ports, action, Continue)
				AllowAlways => perform!(ports, action, AllowAlways(Tools.name(action)))
				Deny(reason) => { content: denied(reason), next: Denied, read: Err(NotRead) }
				Stop => { content: stopped, next: Stopped, read: Err(NotRead) }
			}
		Ok(action) => {
			(ports.on_tool!)(Started(action))
			perform!(ports, action, Continue)
		}
	}
}

## Run the action and report how it went; then `next`, unless Ctrl+C stopped a command.
perform! : Ports, Tools.Action, Next => Handled
perform! = |ports, action, next|
	match (ports.perform!)(action) {
		Ok({ result, note, read }) => {
			(ports.on_tool!)(Finished(action, note))
			{ content: result, next, read }
		}
		Err(Stopped(result)) => { content: result, next: Stopped, read: Err(NotRead) }
	}

## The result of a call to a denied tool, which isn't offered anyway.
turned_off : Str
turned_off = "This tool is turned off."

## Tools set to `ask` need approval, unless the user said "always" to that one.
needs_asking : Tool.Permission, List(Str), Str -> Bool
needs_asking = |permission, allowed, tool| permission == Ask and !allowed.contains(tool)

## The result of a denied call. Without a reason, small models take a
## denial for an error and retry, so it says what to do instead.
denied : Str -> Str
denied = |reason| {
	why = reason.trim()
	if why.is_empty() {
		"The user denied this. Don't try it again; ask the user what to do instead."
	} else {
		"The user denied this: ${why}"
	}
}

## The result of the call at which the user pressed Ctrl+C.
stopped : Str
stopped = "The user stopped this."

## The result of the calls after a denied one.
not_run_denied : Str
not_run_denied = "Not run: the user denied an earlier call."

## The result of the calls after the one the user stopped.
not_run_stopped : Str
not_run_stopped = "Not run: the user stopped the turn."

## What to do with a reply in step `step` (counting from 0).
decide : Chat.Reply, U64, U64 -> [Answer, RunTools(Calls), StepLimit(Calls), GiveUp(Calls)]
decide = |reply, step, max|
	if reply.tool_calls.is_empty() {
		Answer
	} else if step < max {
		RunTools(reply.tool_calls)
	} else if step == max {
		StepLimit(reply.tool_calls)
	} else {
		GiveUp(reply.tool_calls)
	}

Calls : List(Chat.ToolCall)

## The results for tool calls past the limit, which don't run.
past_limit : Calls -> List(Chat.Message)
past_limit = |calls| calls.map(|call| Tool({ call_id: call.id, content: not_run }))

not_run : Str
not_run = "Not run: the step limit is reached. Do not call more tools. Answer with what you have."

## A reply cut off by Ctrl+C: the answer so far, then a note for the model.
## Its tool calls may be incomplete, so they are dropped.
interrupted : Chat.Reply -> Chat.Message
interrupted = |reply| {
	note = "[Interrupted by the user]"
	answer = reply.content.trim()
	Assistant({ content: if (answer.is_empty()) note else "${answer}\n\n${note}", tool_calls: [] })
}

# Tests

reply_with = |calls| { content: "", reasoning: "", tool_calls: calls }

read = { id: "c1", name: "read_file", arguments: "{\"path\":\"a.roc\"}" }

expect decide(reply_with([]), 0, 8) == Answer

expect decide(reply_with([read]), 0, 8) == RunTools([read])

expect decide(reply_with([read]), 7, 8) == RunTools([read])

expect decide(reply_with([read]), 8, 8) == StepLimit([read])

expect decide(reply_with([read]), 9, 8) == GiveUp([read])

expect needs_asking(Allow, [], "read_file") == False

expect needs_asking(Ask, [], "write_file") == True

expect needs_asking(Ask, ["write_file"], "write_file") == False

expect denied("") == "The user denied this. Don't try it again; ask the user what to do instead."

expect denied(" use the tests folder ") == "The user denied this: use the tests folder"

expect interrupted({ content: "Hel", reasoning: "Hm", tool_calls: [] }) == Assistant({ content: "Hel\n\n[Interrupted by the user]", tool_calls: [] })

# Before any answer text, maybe inside a tool call.
expect interrupted(reply_with([{ id: "c1", name: "read_file", arguments: "{\"pa" }])) == Assistant({ content: "[Interrupted by the user]", tool_calls: [] })

expect added({ history: [User("hi")], timings: [], allowed: [], read: [] }, [Assistant({ content: "hello", tool_calls: [] })]).history == [User("hi"), Assistant({ content: "hello", tool_calls: [] })]

expect remember([], Ok("a.roc")) == ["a.roc"]

expect remember(["a.roc"], Ok("a.roc")) == ["a.roc"]

expect remember(["a.roc"], Err(NotRead)) == ["a.roc"]
