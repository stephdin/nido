import "system.md" as system_text : Str
import ../llm/Chat

## The system prompt, kept in `system.md` and embedded at compile time.
Prompt :: [].{
	system : Str
	system = system_text.trim()

	## The first message of every conversation.
	system_message : Chat.Message
	system_message = System(system)
}

expect Prompt.system.starts_with("You are nido")
