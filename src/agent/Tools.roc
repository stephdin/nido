import ./tools/ListDir
import ./tools/PathArg
import ./tools/ReadFile
import ../llm/Chat

## The tools nido offers the model. Each lives in `tools/`; only `run!` has effects.
Tools :: [].{

	## The port for file access. Paths are relative to the project root.
	Files : { read_file! : Str => ReadFile.Outcome, list_dir! : Str => ListDir.Outcome }

	## The tool definitions for the request, as a JSON array.
	definitions : Str
	definitions = "[${Str.join_with([ReadFile.definition, ListDir.definition], ",")}]"

	## Run one tool call and return the text the model gets back.
	run! : Files, Chat.ToolCall => Str
	run! = |files, call|
		match call.name {
			"read_file" =>
				match ReadFile.parse(call.arguments) {
					Ok(path) => ReadFile.result(path, (files.read_file!)(path))
					Err(message) => message
				}
			"list_dir" =>
				match ListDir.parse(call.arguments) {
					Ok(path) => ListDir.result(path, (files.list_dir!)(path))
					Err(message) => message
				}
			name => "Unknown tool: ${name}. Available tools: read_file, list_dir."
		}

	## What the user sees for a call: the tool and its path, or the raw arguments.
	summary : Chat.ToolCall -> { tool : Str, detail : Str }
	summary = |call| {
		detail =
			match (call.name, PathArg.decode(call.arguments)) {
				("list_dir", Ok(path)) if path.trim().is_empty() => "."
				(_, Ok(path)) => path
				_ => call.arguments
			}
		{ tool: call.name, detail }
	}
}

# Tests

call = |name, arguments| { id: "c1", name, arguments }

expect Tools.definitions.starts_with("[{\"function\":{\"description\":\"Read a text file")

expect Tools.summary(call("read_file", "{\"path\":\"src/main.roc\"}")) == { tool: "read_file", detail: "src/main.roc" }

expect Tools.summary(call("read_file", "{\"path\":\"../x\"}")) == { tool: "read_file", detail: "../x" }

expect Tools.summary(call("read_file", "not json")) == { tool: "read_file", detail: "not json" }

expect Tools.summary(call("list_dir", "{}")) == { tool: "list_dir", detail: "." }

expect Tools.summary(call("list_dir", "{\"path\":\"src\"}")) == { tool: "list_dir", detail: "src" }
