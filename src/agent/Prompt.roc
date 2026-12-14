import ../llm/Chat

## The system prompt: one short rule per line, for small models.
Prompt :: [].{

	## The system prompt for a conversation that starts at `now`, an ISO 8601
	## UTC time like `2026-12-15T09:30:00Z`.
	system : Str -> Str
	system = |now|
		[
			"You are nido, a coding assistant in a terminal.",
			"Answer briefly and directly.",
			"Use plain text. Use Markdown only for code blocks.",
			"Say so when you don't know something.",
			"Reply in the language the user writes in.",
			"The conversation started at ${now} (UTC).",
		]
			|> Str.join_with("\n")

	## The first message of every conversation.
	system_message : Str -> Chat.Message
	system_message = |now| System(system(now))
}

expect Prompt.system("2026-12-15T09:30:00Z").starts_with("You are nido")

expect Prompt.system("2026-12-15T09:30:00Z").ends_with("\nThe conversation started at 2026-12-15T09:30:00Z (UTC).")
