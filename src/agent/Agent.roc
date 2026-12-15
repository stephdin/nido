import ../llm/Chat

## The agent loop: ask the model, run the tools it calls, send the results
## back, and repeat until it answers without tool calls.
Agent :: [].{

	## How many rounds of tool calls one prompt may use.
	max_steps : U64
	max_steps = 8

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

	## The tool result for calls that were not run.
	not_run : Str
	not_run = "Not run: the step limit is reached. Do not call more tools. Answer with what you have."

	## The assistant message for a reply cut off by Ctrl+C: the answer so far
	## and a note, so the model knows. Its tool calls may be incomplete and
	## are dropped.
	interrupted : Chat.Reply -> Chat.Message
	interrupted = |reply| {
		note = "[Interrupted by the user]"
		answer = reply.content.trim()
		Assistant({ content: if (answer.is_empty()) note else "${answer}\n\n${note}", tool_calls: [] })
	}

	## Run the loop. `ports.complete!` sends the history with the tool
	## definitions and returns the reply, its timings (collected per step) and
	## whether Ctrl+C cut it off. `ports.run_tool!` runs one call and returns
	## its result text; `on_tool_call!` lets the caller show each call.
	## `ending` is `GaveUp` if the model kept calling tools past the limit,
	## `Interrupted` on Ctrl+C; the history keeps everything up to there.
	run! = |ports, history, tools, max| {
		var $history = history
		var $step = 0.U64
		var $timings = []
		while True {
			completed = (ports.complete!)($history, tools)?
			if completed.interrupted {
				return Ok({ history: $history.append(interrupted(completed.reply)), ending: Interrupted, timings: $timings })
			}
			reply = completed.reply
			$timings = $timings.append(completed.timings)
			$history = $history.append(Assistant({ content: reply.content, tool_calls: reply.tool_calls }))
			match decide(reply, $step, max) {
				Answer => {
					return Ok({ history: $history, ending: Answered, timings: $timings })
				}
				RunTools(calls) => {
					for call in calls {
						(ports.on_tool_call!)(call)
						$history = $history.append(Tool({ call_id: call.id, content: (ports.run_tool!)(call) }))
					}
				}
				StepLimit(calls) => {
					$history = $history.concat(calls.map(|call| Tool({ call_id: call.id, content: not_run })))
				}
				GiveUp(calls) => {
					$history = $history.concat(calls.map(|call| Tool({ call_id: call.id, content: not_run })))
					return Ok({ history: $history, ending: GaveUp, timings: $timings })
				}
			}
			$step = $step + 1
		}
	}
}

reply_with = |calls| { content: "", reasoning: "", tool_calls: calls }

read = { id: "c1", name: "read_file", arguments: "{\"path\":\"a.roc\"}" }

expect Agent.decide(reply_with([]), 0, 8) == Answer

expect Agent.decide(reply_with([read]), 0, 8) == RunTools([read])

expect Agent.decide(reply_with([read]), 7, 8) == RunTools([read])

expect Agent.decide(reply_with([read]), 8, 8) == StepLimit([read])

expect Agent.decide(reply_with([read]), 9, 8) == GiveUp([read])

expect Agent.interrupted({ content: "Hel", reasoning: "Hm", tool_calls: [] }) == Assistant({ content: "Hel\n\n[Interrupted by the user]", tool_calls: [] })

# Interrupted before any answer text, maybe inside a tool call.
expect Agent.interrupted(reply_with([{ id: "c1", name: "read_file", arguments: "{\"pa" }])) == Assistant({ content: "[Interrupted by the user]", tool_calls: [] })
