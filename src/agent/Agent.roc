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

	## Run the loop. `ports.complete!` sends the history with the tool
	## definitions, `ports.run_tool!` runs one call and returns its result text.
	## `on_tool_call!` lets the caller show each call. `complete!` also returns
	## timings, which `run!` collects per step.
	## `finished` is `False` if the model kept calling tools past the limit.
	run! = |ports, history, tools, max| {
		var $history = history
		var $step = 0.U64
		var $timings = []
		while True {
			completed = (ports.complete!)($history, tools)?
			reply = completed.reply
			$timings = $timings.append(completed.timings)
			$history = $history.append(Assistant({ content: reply.content, tool_calls: reply.tool_calls }))
			match decide(reply, $step, max) {
				Answer => {
					return Ok({ history: $history, finished: True, timings: $timings })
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
					return Ok({ history: $history, finished: False, timings: $timings })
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
