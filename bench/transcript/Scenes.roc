## What the recording types into nido, scene by scene. All scenes share one
## project folder, so a session saved in one can be resumed in the next. Pure.
Scenes :: [].{

	## One answer at a prompt, or a change to the fake server. `Garbled` is a
	## line that isn't UTF-8: a numbered question asks again, a free one is cancelled.
	Step : [Type(Str), Garbled, ServerFails, ServerRecovers]

	## One run of nido, ended by Ctrl+D if the steps don't end it. `config`
	## replaces `nido.conf`; `Kept` leaves what the scene before saved. `key` is
	## the OpenCode key, empty for none.
	Scene : {
		name : Str,
		config : [Kept, Written(Str)],
		key : Str,
		steps : List(Step),
	}

	## No scene may reach a preset's built-in URL: `/provider` to another preset
	## and `/resume` across providers stop at the missing key. `<port>` is the
	## fake server's.
	all : List(Scene)
	all = [first_start, commands, opencode, missing_key]
}

first_start : Scenes.Scene
first_start = {
	name: "first start",
	config: Kept,
	key: "",
	steps: [
		# provider, URL, statistics, thinking
		Type(""),
		Type("127.0.0.1:<port>"),
		Type(""),
		Type("9"),
		Type("1"),
		# the first picker: Enter asks again, `broken` fails to load
		Type(""),
		Type("x"),
		Type("3"),
		Type("1"),
		Type("/exit"),
	],
}

commands : Scenes.Scene
commands = {
	name: "commands",
	config: Kept,
	key: "",
	steps: [
		[Type(""), Type("/help"), Type("/context"), Type("/nope")],
		# /model: keep, the same, another, one that fails
		[Type("/model"), Type("")],
		[Type("/model"), Type("7"), Type("1")],
		[Type("/model"), Type("2")],
		[Type("/model"), Type("3")],
		[Type("/model"), Garbled, Type("")],
		# /provider: the active one, asked again, cancelled at the key
		[Type("/provider"), Type("")],
		[Type("/provider"), Garbled, Type("")],
		[Type("/provider"), Type("2"), Type(""), Garbled],
		# /resume without sessions, then the first one
		[Type("/resume"), Type("Hello")],
		# /setup: asked again, then cancelled at the URL
		[Type("/setup"), Garbled, Type(""), Garbled],
		[Type("/setup"), Type(""), Type(""), Type(""), Type("2")],
		[Type("Hello again")],
		# /tools: asked again, then edit_file denied
		[Type("/tools"), Type(""), Garbled],
		List.repeat(Type(""), 4),
		[Type("3")],
		List.repeat(Type(""), 3),
		[Type("/new"), Type("Second session")],
		# /resume: keep, not listed, picked, by number, missing
		[Type("/resume"), Type("")],
		[Type("/resume"), Type("9"), Type("1")],
		[Type("/resume 2"), Type("/resume 99")],
		# a resume that fails, and the ways back from it: the same model, the same
		# provider, the same setup
		[ServerFails, Type("/model"), Type("/resume 1"), Type("Are you there?")],
		[ServerRecovers, Type("/model"), Type("2"), Type("Are you there?")],
		[ServerFails, Type("/resume 1"), ServerRecovers],
		[Type("/provider"), Type("1"), Type("2"), Type("Are you there?")],
		[ServerFails, Type("/resume 1"), ServerRecovers],
		[Type("/setup"), Type(""), Type(""), Type(""), Type(""), Type("Are you there?")],
		[Type("/new"), Type("/context")],
	]
		.fold([], |steps, more| steps.concat(more)),
}

opencode : Scenes.Scene
opencode = {
	name: "opencode",
	config: Written(
		Str.join_with(
			["provider = opencode-go", "url = http://127.0.0.1:<port>/v1", "model = alpha", ""],
			"\n",
		),
	),
	key: "not-a-real-key",
	steps: [
		Type("Hello"),
		Type("/model"),
		Type("2"),
		Type("/new"),
		# /setup moves to llama.cpp at the same server
		Type("/setup"),
		Type("1"),
		Type("http://127.0.0.1:<port>/v1/"),
		Type(""),
		Type(""),
		Type("Hello"),
		Type("/exit"),
	],
}

missing_key : Scenes.Scene
missing_key = {
	name: "missing key",
	config: Kept,
	key: "",
	steps: [
		Type("/resume"),
		Type("3"),
		Type("Hello"),
		# /setup keeps llama.cpp, so the conversation stays away
		Type("/setup"),
		Type(""),
		Type(""),
		Type(""),
		Type(""),
		Type("Hello"),
		Type("/model"),
		Type("1"),
		Type("Hello"),
	],
}

# Tests

# A scene that writes its config names the fake server, never a real one.
expect
	Scenes.all.all(
		|scene|
			match scene.config {
				Kept => True
				Written(text) => text.contains("127.0.0.1:<port>")
			},
	)
