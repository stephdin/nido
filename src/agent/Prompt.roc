import ../llm/Chat
import "../assets/system.md" as template : Str

## The system prompt from `assets/system.md`: one short rule per line, for small models.
Prompt :: [].{

	## `shell` names the shell commands run in, like `bash on Windows`.
	system_message : Str, Str -> Chat.Message
	system_message = |now, shell| System(system(now, shell))
}

## The prompt for a conversation that starts at `now` (ISO 8601 UTC), filled
## in for `{now}` and `{shell}`.
system : Str, Str -> Str
system = |now, shell| Str.replace_each(Str.replace_each(template, "{now}", now), "{shell}", shell).trim()

# Tests

expect system("2026-12-15T09:30:00Z", "bash").starts_with("You are nido")

expect system("2026-12-15T09:30:00Z", "bash on Windows").contains("\nCommands run in bash on Windows.\n")

expect system("2026-12-15T09:30:00Z", "bash").ends_with("\nThe conversation started at 2026-12-15T09:30:00Z (UTC).")
