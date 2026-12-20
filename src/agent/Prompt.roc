import ../llm/Chat
import "system.md" as template : Str

## The system prompt from `system.md`: one short rule per line, for small models.
Prompt :: [].{

	## `shell` names the shell commands run in, like `bash on Windows`;
	## without commands, the line about the shell is left out.
	system_message : Str, Try(Str, [NoCommands]) -> Chat.Message
	system_message = |now, shell| System(system(now, shell))
}

## The prompt for a conversation that starts at `now` (ISO 8601 UTC), filled
## in for `{now}` and `{shell}`.
system : Str, Try(Str, [NoCommands]) -> Str
system = |now, shell| {
	lines = Str.split_on(template, "\n")
	kept =
		match shell {
			Ok(name) => lines.map(|line| Str.replace_each(line, "{shell}", name))
			Err(NoCommands) => lines.keep_if(|line| !line.contains("{shell}"))
		}
	Str.replace_each(Str.join_with(kept, "\n"), "{now}", now).trim()
}

# Tests

expect system("2026-12-15T09:30:00Z", Ok("bash")).starts_with("You are nido")

expect system("2026-12-15T09:30:00Z", Ok("bash on Windows")).contains("\nCommands run in bash on Windows.\n")

expect !system("2026-12-15T09:30:00Z", Err(NoCommands)).contains("Commands")

expect system("2026-12-15T09:30:00Z", Err(NoCommands)).ends_with("\nThe conversation started at 2026-12-15T09:30:00Z (UTC).")
