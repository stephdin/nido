import ../llm/Chat
import "../assets/system.md" as template : Str

## The system prompt from `assets/system.md`: one short rule per line, for small models.
Prompt :: [].{

	system_message : Str -> Chat.Message
	system_message = |now| System(system(now))
}

## The prompt for a conversation that starts at `now` (ISO 8601 UTC), filled in for `{now}`.
system : Str -> Str
system = |now| Str.replace_each(template, "{now}", now).trim()

# Tests

expect system("2026-12-15T09:30:00Z").starts_with("You are nido")

expect system("2026-12-15T09:30:00Z").ends_with("\nThe conversation started at 2026-12-15T09:30:00Z (UTC).")
