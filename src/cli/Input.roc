## What the user typed, read without effects: a server URL, a choice from a
## numbered list, an answer to an approval question, a command or a message.
Input :: [].{

	## A server URL as typed, with the gaps filled: `127.0.0.1:9931` →
	## `http://127.0.0.1:9931/v1`. A URL with a path stays as it is, without
	## a trailing slash.
	server_url : Str -> Str
	server_url = |input| {
		text = input.trim()
		url = if (text.contains("://")) text else "http://${text}"
		host_and_path = (Str.split_on(url, "://").get(1) ?? "").drop_suffix("/")
		has_path = host_and_path.contains("/")
		cleaned = url.drop_suffix("/")
		if (has_path) cleaned else "${cleaned}/v1"
	}

	## What the user typed at a numbered list: a listed number (from 1),
	## nothing, or anything else.
	choice : List(item), Str -> [Chosen(item), Empty, Invalid]
	choice = |items, input| {
		text = input.trim()
		if text.is_empty() {
			return Empty
		}
		match U64.from_str(text) {
			Ok(n) if n >= 1 =>
				match items.get(n - 1) {
					Ok(m) => Chosen(m)
					Err(_) => Invalid
				}
			_ => Invalid
		}
	}

	## What the user typed at the sessions list: a session id, nothing, or
	## anything else.
	session_id : Str -> [Id(U64), Empty, Invalid]
	session_id = |input| {
		text = input.trim()
		if text.is_empty() {
			Empty
		} else {
			match U64.from_str(text) {
				Ok(n) if n >= 1 => Id(n)
				_ => Invalid
			}
		}
	}

	## What the user typed at an approval question.
	answer : Str -> [Yes, No, Always, Invalid]
	answer = |input|
		match input.trim().with_ascii_lowercased() {
			"y" | "yes" => Yes
			"n" | "no" => No
			"a" | "always" => Always
			_ => Invalid
		}

	## What the user typed at the chat prompt: a command, or a message for the
	## model. A line with a space in it is a message, even one starting with `/`,
	## except `/resume <id>`.
	Command : [
		Empty,
		Message(Str),
		Unknown(Str),
		New,
		Model,
		Provider,
		Setup,
		Tools,
		Context,
		Resume(Try(U64, [Unnumbered])),
		Help,
		Quit,
	]

	## A command as `/help` lists it.
	Row : {
		word : Str,
		does : Str,
		command : Command,
	}

	## The commands in the order of `/help`: the word typed, what it does for
	## `/help`, and its tag. A command missing here can't be typed.
	commands : List(Row)
	commands = [
		{ word: "/new", does: "start a new conversation", command: New },
		{ word: "/model", does: "pick a model", command: Model },
		{ word: "/provider", does: "switch the provider and model", command: Provider },
		{ word: "/setup", does: "change the settings", command: Setup },
		{ word: "/tools", does: "choose what the model may do", command: Tools },
		{ word: "/context", does: "show what the model is given", command: Context },
		{
			word: "/resume",
			does: "resume a saved session (or /resume <id>)",
			command: Resume(Err(Unnumbered)),
		},
		{ word: "/help", does: "list commands and keys", command: Help },
		{ word: "/exit", does: "quit", command: Quit },
	]

	## The command a line is, by the table; `/resume` may have a number after it.
	command : Str -> Command
	command = |line| {
		text = line.trim()
		match commands.keep_if(|row| row.word == text).first() {
			Ok(row) => return row.command
			Err(_) => {}
		}

		if text.is_empty() {
			Empty
		} else if text.starts_with("/resume ") {
			match U64.from_str(text.drop_prefix("/resume ").trim()) {
				Ok(n) if n >= 1 => Resume(Ok(n))
				_ => Unknown(text)
			}
		} else if text.starts_with("/") and !text.contains(" ") {
			Unknown(text)
		} else {
			Message(text)
		}
	}
}

# Tests

expect Input.server_url("127.0.0.1:9931") == "http://127.0.0.1:9931/v1"

expect Input.server_url(" http://host:9931/ ") == "http://host:9931/v1"

expect Input.server_url("https://example.com/api/v1") == "https://example.com/api/v1"

expect Input.server_url("http://192.168.2.153:9931/v1") == "http://192.168.2.153:9931/v1"

expect Input.server_url("http://host:9931/v1/") == "http://host:9931/v1"

expect Input.choice(["a", "b"], " 2 ") == Chosen("b")

expect Input.choice(["a"], "") == Empty

expect Input.choice(["a"], "0") == Invalid

expect Input.choice(["a"], "2") == Invalid

expect Input.choice(["a"], "a") == Invalid

expect Input.session_id(" 12 ") == Id(12)

expect Input.session_id("") == Empty

expect Input.session_id("0") == Invalid

expect Input.session_id("x") == Invalid

expect Input.answer(" Y ") == Yes

expect Input.answer("no") == No

expect Input.answer("") == Invalid

expect Input.answer("a") == Always

expect Input.answer("x") == Invalid

# Each word gives its own command.
expect Input.commands.all(|row| Input.command(row.word) == row.command)

expect Input.command("") == Empty

expect Input.command("  ") == Empty

expect Input.command("/exit") == Quit

expect Input.command(" /help ") == Help

expect Input.command("/foo") == Unknown("/foo")

expect Input.command("/context") == Context

expect Input.command("/resume") == Resume(Err(Unnumbered))

expect Input.command("/resume 12") == Resume(Ok(12))

expect Input.command("/resume 0") == Unknown("/resume 0")

expect Input.command("/resume x") == Unknown("/resume x")

expect Input.command("/provider") == Provider

expect Input.command("/provider x") == Message("/provider x")

expect Input.command("/providers") == Unknown("/providers")

# A slash word with a space is a message for the model.
expect Input.command("/foo bar") == Message("/foo bar")

expect Input.command("/context x") == Message("/context x")

expect Input.command(" fix the parser ") == Message("fix the parser")
