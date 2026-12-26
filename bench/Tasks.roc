## The benchmark tasks: fixtures, prompts and what each one checks. Pure.
Tasks :: [].{

	## One thing a task checks after the turn. File checks read the workspace
	## before they are evaluated; the rest look at the parsed turn.
	Check : [
		Used({ tool : Str, detail : Str }),
		AnyUsed(List({ tool : Str, detail : Str })),
		NoTools,
		File({ path : Str, content : Str }),
		FileTrimmed({ path : Str, content : Str }),
		FileContains({ path : Str, text : Str }),
		Present(Str),
		Missing(Str),
		AnswerHas(Str),
		AnswerHasIgnoreCase(Str),
		TranscriptHas(Str),
	]

	## One benchmark task: a fresh project, one prompt, and its checks.
	Task : {
		name : Str,
		description : Str,
		prompt : Str,
		files : List({ path : Str, content : Str }),
		checks : List(Check),
	}

	## Every task, in the order the benchmark runs them.
	all : List(Task)
	all = [
		{
			name: "chat",
			description: "plain answer without tools",
			prompt: "Reply with exactly one word: pong",
			files: [{ path: "note.txt", content: "benchmark fixture\n" }],
			checks: [NoTools, AnswerHasIgnoreCase("pong")],
		},
		{
			name: "read_file",
			description: "read a file and answer from it",
			prompt: words([
				"Use read_file to read src/secret.txt.",
				"What is the value of magic?",
				"Reply with only the value.",
			]),
			files: [{ path: "src/secret.txt", content: "name = nido\nmagic = zebra-42\n" }],
			checks: [
				Used({ tool: "read_file", detail: "src/secret.txt" }),
				AnswerHas("zebra-42"),
			],
		},
		{
			name: "list_dir",
			description: "list a folder, including a subfolder",
			prompt: "Use list_dir to list the entries in src. Reply with only their names.",
			files: [
				{ path: "src/a.txt", content: "a\n" },
				{ path: "src/b.txt", content: "b\n" },
				{ path: "src/sub/c.txt", content: "c\n" },
				{ path: "docs/readme.md", content: "docs\n" },
			],
			checks: [
				Used({ tool: "list_dir", detail: "src" }),
				AnswerHas("a.txt"),
				AnswerHas("b.txt"),
				AnswerHas("sub"),
			],
		},
		{
			name: "grep",
			description: "literal search across files",
			prompt: words([
				"Use grep to search the project for needle.",
				"Reply with only the paths of files that contain it.",
			]),
			files: [
				{ path: "src/one.txt", content: "alpha\nneedle here\n" },
				{ path: "src/two.txt", content: "beta\n" },
				{ path: "docs/needle.txt", content: "needle\n" },
			],
			checks: [
				Used({ tool: "grep", detail: "needle" }),
				AnswerHas("one.txt"),
				AnswerHas("needle.txt"),
			],
		},
		{
			name: "find_path",
			description: "glob search for files",
			prompt: words([
				"Use find_path with the pattern **/*.txt to find all .txt files.",
				"Reply with only their paths.",
			]),
			files: [
				{ path: "src/a.txt", content: "a\n" },
				{ path: "src/nested/b.txt", content: "b\n" },
				{ path: "docs/c.txt", content: "c\n" },
				{ path: "top.txt", content: "t\n" },
			],
			checks: [
				Used({ tool: "find_path", detail: "**/*.txt" }),
				AnswerHas("a.txt"),
				AnswerHas("b.txt"),
				AnswerHas("c.txt"),
				AnswerHas("top.txt"),
			],
		},
		{
			name: "write_file",
			description: "create a new file with approval",
			prompt: words([
				"Use write_file to create notes/hello.txt containing the exact text \"hello",
				"from nido\".",
				"Reply done.",
			]),
			files: [{ path: "README.md", content: "fixture\n" }],
			checks: [
				Used({ tool: "write_file", detail: "notes/hello.txt" }),
				FileTrimmed({ path: "notes/hello.txt", content: "hello from nido" }),
			],
		},
		{
			name: "edit_file",
			description: "read first, then approved edit",
			prompt: words([
				"Use read_file on src/greet.txt,",
				"then use edit_file to replace Hello with Hi in it.",
				"Reply done.",
			]),
			files: [{ path: "src/greet.txt", content: "Hello, world!\nGoodbye.\n" }],
			checks: [
				Used({ tool: "read_file", detail: "src/greet.txt" }),
				Used({ tool: "edit_file", detail: "src/greet.txt" }),
				File({ path: "src/greet.txt", content: "Hi, world!\nGoodbye.\n" }),
			],
		},
		{
			name: "run_command",
			description: "run a project command with approval",
			prompt: words([
				"Use run_command to run this command: python sum.py.",
				"Reply with only its output.",
			]),
			files: [{ path: "sum.py", content: "print(40 + 2)\n" }],
			checks: [
				Used({ tool: "run_command", detail: "python sum.py" }),
				AnswerHas("42"),
			],
		},
		{
			name: "delete_path",
			description: "delete a file with approval",
			prompt: "Use delete_path to delete src/junk.txt. Reply done.",
			files: [
				{ path: "src/junk.txt", content: "junk\n" },
				{ path: "src/keep.txt", content: "keep\n" },
			],
			checks: [
				Used({ tool: "delete_path", detail: "src/junk.txt" }),
				Missing("src/junk.txt"),
				Present("src/keep.txt"),
			],
		},
		{
			name: "move_path",
			description: "move a file with approval",
			prompt: "Use move_path to move src/old.txt to src/moved.txt. Reply done.",
			files: [
				{ path: "src/old.txt", content: "payload\n" },
				{ path: "src/keep.txt", content: "keep\n" },
			],
			checks: [
				Used({ tool: "move_path", detail: "src/old.txt" }),
				Missing("src/old.txt"),
				File({ path: "src/moved.txt", content: "payload\n" }),
				Present("src/keep.txt"),
			],
		},
		{
			name: "fix_and_test",
			description: "multi-step read, edit, then run a check",
			prompt: words([
				"The add function in calc.py is wrong: add(2, 3) should return 5,",
				"but it returns -1.",
				"Use read_file to read calc.py, use edit_file to fix the bug,",
				"then use run_command to run python check.py.",
				"Reply with PASS if the check passes.",
			]),
			files: [
				{ path: "calc.py", content: "def add(a, b):\n    return a - b\n" },
				{
					path: "check.py",
					content: Str.join_with(
						[
							"from calc import add",
							"",
							"result = add(2, 3)",
							"if result != 5:",
							"    print(f\"FAIL: add(2, 3) = {result}\")",
							"    raise SystemExit(1)",
							"",
							"print(\"PASS\")",
							"",
						],
						"\n",
					),
				},
			],
			checks: [
				FileContains({ path: "calc.py", text: "return a + b" }),
				AnyUsed([
					{ tool: "edit_file", detail: "calc.py" },
					{ tool: "write_file", detail: "calc.py" },
				]),
				Used({ tool: "run_command", detail: "check.py" }),
				TranscriptHas("PASS"),
				AnswerHasIgnoreCase("pass"),
			],
		},
	]

	## `nido.conf` for a task workspace.
	config_text : Str, Str -> Str
	config_text = |url, model|
		Str.join_with(
			[
				"# nido.conf for a benchmark task",
				"url = ${url}",
				"model = ${model}",
				"display.statistics = yes",
				"display.thinking = collapsed",
				"tools.read_file = allow",
				"tools.list_dir = allow",
				"tools.grep = allow",
				"tools.find_path = allow",
				"tools.write_file = ask",
				"tools.edit_file = ask",
				"tools.delete_path = ask",
				"tools.move_path = ask",
				"tools.run_command = ask",
				"",
			],
			"\n",
		)

	## The workspace paths a task's checks need to read.
	paths_of : Task -> List(Str)
	paths_of = |task| {
		var $paths = []
		for check in task.checks {
			for path in check_paths(check) {
				if !$paths.contains(path) {
					$paths = $paths.append(path)
				}
			}
		}
		$paths
	}
}

## A prompt written over several lines.
words : List(Str) -> Str
words = |parts| Str.join_with(parts, " ")

check_paths : Tasks.Check -> List(Str)
check_paths = |check|
	match check {
		File({ path, .. }) => [path]
		FileTrimmed({ path, .. }) => [path]
		FileContains({ path, .. }) => [path]
		Present(path) => [path]
		Missing(path) => [path]
		_ => []
	}

# Tests

expect Tasks.all.len() == 11

expect {
	match Tasks.all.get(5) {
		Ok(task) => Tasks.paths_of(task) == ["notes/hello.txt"]
		Err(_) => False
	}
}

expect {
	task = {
		name: "a",
		description: "",
		prompt: "",
		files: [],
		checks: [Present("a.txt"), Missing("b.txt")],
	}
	Tasks.paths_of(task) == ["a.txt", "b.txt"]
}

expect Tasks.config_text("http://x/v1", "m").contains("tools.run_command = ask")
