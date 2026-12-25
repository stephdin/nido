import ./Prompt
import ./Session
import ./Tool
import ./Tools
import ../llm/Chat

## Saved conversations: the stored shape of a conversation, the store port,
## and the pure pieces around it (title, relative time, column encoding).
Transcript :: [].{

	## One saved conversation as the list shows it.
	Summary : {
		id : U64,
		title : Str,
		updated_ms : U64,
		messages : U64,
		model : Str,
	}

	## What `save!` writes: an existing session id or a new one, the
	## conversation (with its provider and model), the folder in use and the
	## current time.
	Saved : {
		id : Try(U64, [Unsaved]),
		conversation : Session.Conversation,
		folder : Str,
		now_ms : U64,
	}

	## A loaded session: its id and metadata, the conversation (with the
	## provider and model it was saved on) and its folder.
	Stored : {
		id : U64,
		conversation : Session.Conversation,
		folder : Str,
		created_ms : U64,
		updated_ms : U64,
	}

	## The port the SQLite adapter implements.
	Store : {
		save! : Saved => Try(U64, [StoreErr(Str)]),
		load! : U64 => Try(Stored, [StoreErr(Str), Missing]),
		recent! : U64 => Try(List(Summary), [StoreErr(Str)]),
	}

	## The conversation columns other than `started` and the messages.
	Encoded : {
		session_id : Str,
		provider : Str,
		model : Str,
		permissions : Str,
		allowed : Str,
		read : Str,
		instructions : Str,
	}

	## The columns a stored conversation is rebuilt from.
	DecodeInput : {
		session_id : Str,
		provider : Str,
		model : Str,
		started : Str,
		permissions : Str,
		allowed : Str,
		read : Str,
		instructions : Str,
		messages : List(Chat.Message),
	}

	## The title of a conversation: the first line of its first user message,
	## shortened, or `New session`.
	title : List(Chat.Message) -> Str
	title = |messages| {
		first_user =
			messages
				.keep_if(
					|message|
						match message {
							User(_) => True
							_ => False
						},
				)
				.first()
		match first_user {
			Ok(User(text)) => {
				line = Str.split_on(text, "\n").first() ?? ""
				trimmed = line.trim()
				if trimmed.is_empty() {
					"New session"
				} else {
					Tool.shorten(trimmed, 60)
				}
			}
			_ => "New session"
		}
	}

	## The conversation's columns as text for SQLite.
	encode : Session.Conversation -> Encoded
	encode = |conversation| {
		{
			session_id: conversation.session_id,
			provider: conversation.provider,
			model: conversation.model,
			permissions: encode_permissions(conversation.permissions),
			allowed: Json.to_str(conversation.allowed),
			read: Json.to_str(conversation.read),
			instructions: encode_instructions(conversation.instructions),
		}
	}

	## Rebuild a conversation from its columns and messages.
	decode : DecodeInput -> Try(Session.Conversation, [BadData(Str)])
	decode = |input| {
		permissions = decode_permissions(input.permissions)?
		allowed = decode_strings(input.allowed)?
		read = decode_strings(input.read)?
		instructions =
			if input.instructions.is_empty() {
				Err(Missing)
			} else {
				Ok(decode_instructions(input.instructions)?)
			}
		Ok({
			session_id: input.session_id,
			provider: input.provider,
			model: input.model,
			messages: input.messages,
			allowed,
			read,
			started: input.started,
			permissions,
			instructions,
		})
	}

	## `just now`, `2m ago`, `3h ago`, `4d ago`.
	relative : U64, U64 -> Str
	relative = |updated_ms, now_ms| {
		elapsed = if (now_ms > updated_ms) now_ms - updated_ms else 0
		minutes = elapsed // 60000
		if elapsed < 60000 {
			"just now"
		} else if minutes < 60 {
			"${minutes.to_str()}m ago"
		} else if elapsed < 86400000 {
			"${(elapsed // 3600000).to_str()}h ago"
		} else {
			"${(elapsed // 86400000).to_str()}d ago"
		}
	}
}

## A permission as it is stored in the database.
permission_word : Tool.Permission -> Str
permission_word = |permission|
	match permission {
		Allow => "allow"
		Ask => "ask"
		Deny => "deny"
	}

## The permission a stored word names.
permission_from_word : Str -> Try(Tool.Permission, [BadData(Str)])
permission_from_word = |word|
	match word {
		"allow" => Ok(Allow)
		"ask" => Ok(Ask)
		"deny" => Ok(Deny)
		other => Err(BadData("Unknown permission: ${other}."))
	}

## The permissions as JSON: `[{"permission": "allow", "tool": "read_file"}]`.
encode_permissions : Tools.Permissions -> Str
encode_permissions = |permissions|
	Json.to_str(
		permissions.map(
			|entry| { tool: entry.tool, permission: permission_word(entry.permission) },
		),
	)

## A stored permission entry, before its word becomes a tag.
PermissionsJson : { tool : Str, permission : Str }

## The permissions back from their JSON.
decode_permissions : Str -> Try(Tools.Permissions, [BadData(Str)])
decode_permissions = |text| {
	parsed : List(PermissionsJson)
	parsed = Json.parse(text) ? |InvalidJson(message)| BadData(message)
	var $permissions = []
	for entry in parsed {
		permission = permission_from_word(entry.permission)?
		$permissions = $permissions.append({ tool: entry.tool, permission })
	}
	Ok($permissions)
}

## A JSON array of strings, as stored for the allowed tools and read paths.
decode_strings : Str -> Try(List(Str), [BadData(Str)])
decode_strings = |text| {
	values : List(Str)
	values = Json.parse(text) ? |InvalidJson(message)| BadData(message)
	Ok(values)
}

## The fitted `AGENTS.md` as JSON, or empty when there was none.
encode_instructions : Try(Prompt.Instructions, [Missing]) -> Str
encode_instructions = |instructions|
	match instructions {
		Ok(fitted) =>
			Json.to_str({
				text: fitted.text,
				shown_chars: fitted.shown_chars,
				total_chars: fitted.total_chars,
			})
		Err(Missing) => ""
	}

InstructionsJson : {
	text : Str,
	shown_chars : U64,
	total_chars : U64,
}

## The fitted `AGENTS.md` back from its JSON.
decode_instructions : Str -> Try(Prompt.Instructions, [BadData(Str)])
decode_instructions = |text| {
	parsed : InstructionsJson
	parsed = Json.parse(text) ? |InvalidJson(message)| BadData(message)
	Ok({
		text: parsed.text,
		shown_chars: parsed.shown_chars,
		total_chars: parsed.total_chars,
	})
}

# Tests

conversation : Session.Conversation
conversation = {
	session_id: "ses_000000001234abcd",
	provider: "llama.cpp",
	model: "qwen3-8b",
	messages: [System("Be brief."), User("hi")],
	allowed: ["write_file"],
	read: ["a.roc"],
	started: "2026-12-23T00:00:00Z",
	permissions: Tools.defaults,
	instructions: Ok({ text: "Be brief.", shown_chars: 9, total_chars: 9 }),
}

expect Transcript.title([System("Be brief."), User("  Fix the parser bug  \nmore"), User("later")]) == "Fix the parser bug"

expect Transcript.title([System("Be brief."), User("\nnext")]) == "New session"

expect Transcript.title([System("Be brief."), User("   ")]) == "New session"

expect Transcript.title([System("Be brief.")]) == "New session"

expect Transcript.title([]) == "New session"

expect Transcript.title([User(Str.repeat("a", 80))]) == "${Str.repeat("a", 60)}…"

expect Transcript.relative(0, 0) == "just now"

expect Transcript.relative(0, 59999) == "just now"

expect Transcript.relative(0, 60000) == "1m ago"

expect Transcript.relative(0, 3599999) == "59m ago"

expect Transcript.relative(0, 3600000) == "1h ago"

expect Transcript.relative(0, 86399999) == "23h ago"

expect Transcript.relative(0, 86400000) == "1d ago"

# A clock that went backwards is not in the future.
expect Transcript.relative(1000, 0) == "just now"

expect decode_permissions(encode_permissions(Tools.defaults)) == Ok(Tools.defaults)

expect decode_permissions("[]") == Ok([])

expect decode_permissions("nope").is_err()

expect decode_permissions("[{\"tool\":\"x\",\"permission\":\"maybe\"}]") == Err(BadData("Unknown permission: maybe."))

expect decode_strings("[\"a\",\"b\"]") == Ok(["a", "b"])

expect decode_strings("[]") == Ok([])

expect decode_strings("nope").is_err()

expect encode_instructions(Err(Missing)) == ""

expect decode_instructions(encode_instructions(Ok({ text: "Be brief.", shown_chars: 9, total_chars: 9 }))) == Ok({ text: "Be brief.", shown_chars: 9, total_chars: 9 })

expect decode_instructions("nope").is_err()

expect {
	encoded = Transcript.encode(conversation)
	expected = Ok(conversation)
	Transcript.decode({
		session_id: encoded.session_id,
		provider: encoded.provider,
		model: encoded.model,
		started: conversation.started,
		permissions: encoded.permissions,
		allowed: encoded.allowed,
		read: encoded.read,
		instructions: encoded.instructions,
		messages: conversation.messages,
	}) == expected and encoded.session_id == conversation.session_id
}

expect {
	encoded = Transcript.encode({ ..conversation, instructions: Err(Missing) })
	Transcript.decode({
		session_id: encoded.session_id,
		provider: encoded.provider,
		model: encoded.model,
		started: conversation.started,
		permissions: encoded.permissions,
		allowed: encoded.allowed,
		read: encoded.read,
		instructions: encoded.instructions,
		messages: conversation.messages,
	}) == Ok({ ..conversation, instructions: Err(Missing) })
}
