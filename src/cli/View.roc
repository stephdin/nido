import ./Ansi
import ../agent/Tools
import ../llm/Chat
import ../llm/Models

## Everything nido prints, as pure functions returning text.
View :: [].{
	title : Models.Model -> Str
	title = |model|
		[
			Ansi.bold("nido"),
			Ansi.dim("loaded model: ${model.name}"),
			Ansi.dim("/models lists the models · /exit or Ctrl+C quits"),
			"",
		]
			|> Str.join_with("\n")

	## A blank line, then the spinner text. Repl erases only the spinner line,
	## so the blank line stays and separates each step from the one before.
	thinking : Str
	thinking = "\n${Ansi.dim("thinking…")}"

	## Reasoning dimmed with a blank line after it, then the answer and a blank
	## line. The blank line before comes from `thinking`. Repl prints this with
	## `Stdout.line!`, which adds the last newline. Steps that only call tools
	## often have no answer, and some have no reasoning either.
	reply : Chat.Reply -> Str
	reply = |r| {
		reasoning = r.reasoning.trim()
		content = r.content.trim()
		if content.is_empty() {
			if (reasoning.is_empty()) "" else "${Ansi.dim(reasoning)}\n"
		} else if reasoning.is_empty() {
			"${content}\n"
		} else {
			"${Ansi.dim(reasoning)}\n\n${content}\n"
		}
	}

	## One line per tool call, e.g. `› reading src/main.roc`: the verb in
	## cyan so it stands out from the dim reasoning, the path in normal text.
	tool_call : Chat.ToolCall -> Str
	tool_call = |call| {
		s = Tools.summary(call)
		verb =
			match s.tool {
				"read_file" => "reading"
				"list_dir" => "listing"
				other => other
			}
		"${Ansi.cyan("› ${verb}")} ${s.detail}"
	}

	stopped : Str
	stopped = "Stopped: the model kept calling tools after the step limit."

	## One line per model. `*` marks the model in use.
	models : Str, List(Models.Model), Str -> Str
	models = |base_url, list, current_id| {
		if list.is_empty() {
			return "The server at ${base_url} lists no models."
		}
		lines = list.map(
			|m| {
				marker = if (m.id == current_id) "*" else " "
				"${marker} ${m.id} (${m.status})"
			},
		)
		"Models at ${base_url}:\n${Str.join_with(lines, "\n")}"
	}

	error = |err|
		match err {
			ConfigMissing => "Could not read nido.json. Copy nido.example.json to get started."
			ConfigInvalid(msg) => "nido.json is invalid: ${msg}"
			NoneLoaded => "No model is loaded. Load one on the server, then start nido again."
			TransportErr(msg) => msg
			BadStatus(code, body) => "The server answered ${code.to_str()}: ${body}"
			InvalidJson(msg) => "Could not decode the server's answer: ${msg}"
			NoChoices => "The server's answer contained no message."
		}
}

expect View.reply({ content: " Hi. ", reasoning: "", tool_calls: [] }) == "Hi.\n"

expect View.reply({ content: "", reasoning: " Let me look. ", tool_calls: [] }) == "${Ansi.dim("Let me look.")}\n"

expect View.reply({ content: "Hi.", reasoning: "Greet.\n", tool_calls: [] }) == "${Ansi.dim("Greet.")}\n\nHi.\n"

expect View.reply({ content: "", reasoning: "", tool_calls: [] }) == ""

expect View.tool_call({ id: "c1", name: "read_file", arguments: "{\"path\":\"src/main.roc\"}" }) == "${Ansi.cyan("› reading")} src/main.roc"

expect View.tool_call({ id: "c1", name: "list_dir", arguments: "{}" }) == "${Ansi.cyan("› listing")} ."

expect View.models("u", [{ id: "a", name: "A", status: "loaded" }, { id: "b", name: "B", status: "unloaded" }], "b") == "Models at u:\n  a (loaded)\n* b (unloaded)"

expect View.models("u", [], "b") == "The server at u lists no models."

expect View.error(BadStatus(404.U16, "gone")) == "The server answered 404: gone"
