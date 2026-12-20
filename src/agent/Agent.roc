import ./Tools
import ./tools/Tool
import ../llm/Chat

## The agent loop: ask the model, run the tools it calls, send the results
## back, and repeat until it answers without tool calls.
Agent :: [].{

	## How many rounds of tool calls one prompt may use.
	max_steps : U64
	max_steps = 8

	## Run the loop through `ports`. `permissions` per tool; `allowed`: tools the
	## user said "always" to. Returns the history, the timings of each step,
	## `allowed` and the `ending`: `Answered`, `GaveUp` (past the step limit) or
	## `Interrupted` (also Ctrl+C at an approval question).
	run! = |ports, history, permissions, max, allowed| {
		tools = Tools.definitions(permissions)
		var $history = history
		var $step = 0.U64
		var $timings = []
		var $allowed = allowed
		while True {
			completed = (ports.complete!)($history, tools)?
			if completed.interrupted {
				return Ok({ history: $history.append(interrupted(completed.reply)), ending: Interrupted, timings: $timings, allowed: $allowed })
			}

			reply = completed.reply
			$timings = $timings.append(completed.timings)
			$history = $history.append(Assistant({ content: reply.content, tool_calls: reply.tool_calls }))

			match decide(reply, $step, max) {
				Answer => {
					return Ok({ history: $history, ending: Answered, timings: $timings, allowed: $allowed })
				}
				RunTools(calls) => {
					# After a denial or Ctrl+C, the remaining calls are not run.
					var $state = Running
					for call in calls {
						match $state {
							Running => {
								match handle!(ports, permissions, $allowed, call) {
									Done(content) => {
										$history = $history.append(Tool({ call_id: call.id, content }))
									}
									Always(tool, content) => {
										$allowed = $allowed.append(tool)
										$history = $history.append(Tool({ call_id: call.id, content }))
									}
									Denied(content) => {
										$state = AfterDenial
										$history = $history.append(Tool({ call_id: call.id, content }))
									}
									Stopped(content) => {
										$state = AfterStop
										$history = $history.append(Tool({ call_id: call.id, content }))
									}
								}
							}
							AfterDenial => {
								(ports.on_tool!)(Skipped(call))
								$history = $history.append(Tool({ call_id: call.id, content: not_run_denied }))
							}
							AfterStop => {
								$history = $history.append(Tool({ call_id: call.id, content: not_run_stopped }))
							}
						}
					}
					if $state == AfterStop {
						return Ok({ history: $history, ending: Interrupted, timings: $timings, allowed: $allowed })
					}
				}
				StepLimit(calls) => {
					$history = $history.concat(calls.map(|call| Tool({ call_id: call.id, content: not_run })))
				}
				GiveUp(calls) => {
					$history = $history.concat(calls.map(|call| Tool({ call_id: call.id, content: not_run })))
					return Ok({ history: $history, ending: GaveUp, timings: $timings, allowed: $allowed })
				}
			}
			$step = $step + 1
		}
	}
}

## One tool call: check it, ask the user if it changes something, run it.
## `Always`: allowed for the session. `Stopped`: Ctrl+C at the question or
## while a command runs.
handle! = |ports, permissions, allowed, call| {
	permission = Tools.permission(permissions, call.name)
	if permission == Deny {
		(ports.on_tool!)(Refused(call, turned_off))
		return Done(turned_off)
	}
	match (ports.prepare!)(call) {
		Err(message) => {
			(ports.on_tool!)(Refused(call, message))
			Done(message)
		}
		Ok(action) if needs_asking(permission, allowed, Tools.name(action)) =>
			match (ports.approve!)(action) {
				Allow => ran(ports, action, |content| Done(content))
				AllowAlways => ran(ports, action, |content| Always(Tools.name(action), content))
				Deny(reason) => Denied(denied(reason))
				Stop => Stopped(stopped)
			}
		Ok(action) => {
			(ports.on_tool!)(Ran(action))
			ran(ports, action, |content| Done(content))
		}
	}
}

## The result of a call to a denied tool, which isn't offered anyway.
turned_off : Str
turned_off = "This tool is turned off."

## Perform the action and report its note; the outcome of `handle!`.
ran = |ports, action, done|
	match (ports.perform!)(action) {
		Ok({ text, note }) => {
			(ports.on_tool!)(Performed(action, note))
			done(text)
		}
		Err(Stopped(content)) => Stopped(content)
	}

## Tools set to `ask` need approval, unless the user said "always" to that one.
needs_asking : Tool.Permission, List(Str), Str -> Bool
needs_asking = |permission, allowed, tool| permission == Ask and !allowed.contains(tool)

## The result of a denied call. Without a reason, small models take a
## denial for an error and retry, so it says what to do instead.
denied : Str -> Str
denied = |reason| {
	why = reason.trim()
	if (why.is_empty()) "The user denied this. Don't try it again; ask the user what to do instead." else "The user denied this: ${why}"
}

## The result of the call at which the user pressed Ctrl+C.
stopped : Str
stopped = "The user stopped this."

## The result of the calls after a denied one.
not_run_denied : Str
not_run_denied = "Not run: the user denied an earlier call."

## The result of the calls after it.
not_run_stopped : Str
not_run_stopped = "Not run: the user stopped the turn."

## What to do with a reply in round `step` (counting from 0).
decide : Chat.Reply, U64, U64 -> [Answer, RunTools(List(Chat.ToolCall)), StepLimit(List(Chat.ToolCall)), GiveUp(List(Chat.ToolCall))]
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

## The result for tool calls past the limit.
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
