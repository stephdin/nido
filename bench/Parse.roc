## Pure parsing for the benchmark: the markers nido prints, its transcript,
## tool lines, answer text and usage line. No effects.
Parse :: [].{

	## What nido did with one tool: the tool, its detail, and whether it ran.
	Action : {
		tool : Str,
		detail : Str,
		approved : Bool,
	}

	## The control markers nido writes while waiting for input.
	Marker : [Prompt, Approve, Why]

	## A marker found in the pending output, split around it.
	MarkerFound : {
		kind : Marker,
		before : List(U8),
		after : List(U8),
	}

	## A turn's tokens, parsed from the usage line (`0` if unknown).
	Usage : {
		text : Str,
		prompt_tokens : Try(U64, [Unknown]),
		generated_tokens : Try(U64, [Unknown]),
	}

	## The first input marker in `bytes`, or `Err(None)`.
	find_marker : List(U8) -> Try(MarkerFound, [None])
	find_marker = |bytes| {
		n = bytes.len()
		var $i = 0.U64
		var $found = Err(None)
		var $searching = True
		while $searching and $i < n {
			match marker_at(bytes, $i) {
				Ok(hit) => {
					$found = Ok({
						kind: hit.kind,
						before: bytes.take_first($i),
						after: bytes.drop_first($i + hit.len),
					})
					$searching = False
				}
				Err(None) => {
					$i = $i + 1
				}
			}
		}
		$found
	}

	## Raw output as a readable transcript: ANSI codes removed, line overwrites
	## (clear line) applied like a terminal.
	clean : List(U8) -> Str
	clean = |bytes| {
		n = bytes.len()
		var $lines = []
		var $current = []
		var $i = 0.U64
		while $i < n {
			b = bytes.get($i) ?? 0
			if b == 27 and $i + 1 < n and (bytes.get($i + 1) ?? 0) == 91 {
				end = csi_end(bytes, $i + 2)
				is_clear =
					end == $i + 3
						and (bytes.get($i + 2) ?? 0) == 50
						and (bytes.get(end) ?? 0) == 75
				if is_clear {
					$current = []
				}
				$i = end + 1
			} else if b == 27 and $i + 1 < n and (bytes.get($i + 1) ?? 0) == 93 {
				$i = osc_end(bytes, $i + 2)
			} else if b == 13 {
				$i = $i + 1
			} else if b == 10 {
				$lines = $lines.append(Str.from_utf8_lossy($current))
				$current = []
				$i = $i + 1
			} else {
				$current = $current.append(b)
				$i = $i + 1
			}
		}
		if !$current.is_empty() {
			$lines = $lines.append(Str.from_utf8_lossy($current))
		}
		Str.join_with($lines, "\n")
	}

	## Tool calls nido ran without asking: `▸ reading src/a.roc`.
	parse_started : Str -> List(Action)
	parse_started = |text| {
		var $actions = []
		for line in Str.split_on(text, "\n") {
			match started_in(line.trim()) {
				Ok(action) => {
					$actions = $actions.append(action)
				}
				Err(None) => {}
			}
		}
		$actions
	}

	## The last tool preview in an approval block (`▸ write a file`), as the
	## action it would run if `approved`.
	parse_preview_action : Str, Bool -> Try(Action, [None])
	parse_preview_action = |text, approved| {
		var $last = Err(None)
		for line in Str.split_on(text, "\n") {
			match preview_in(line.trim(), approved) {
				Ok(action) => {
					$last = Ok(action)
				}
				Err(None) => {}
			}
		}
		$last
	}

	## The answer the user sees, without status lines, tool lines or notes.
	extract_answer : Str -> Str
	extract_answer = |text| {
		var $kept = []
		for line in Str.split_on(text, "\n") {
			stripped = line.trim()
			show =
				!stripped.is_empty()
					and !stripped.starts_with("›")
					and !line.starts_with("  ")
					and !ignored_line(stripped)
					and !is_usage_line(stripped)
			if show {
				$kept = $kept.append(stripped)
			}
		}
		Str.join_with($kept, "\n").trim()
	}

	## The last usage line in a transcript and its prompt/generated tokens.
	parse_usage : Str -> Usage
	parse_usage = |text| {
		var $last = ""
		for line in Str.split_on(text, "\n") {
			stripped = line.trim()
			if is_usage_line(stripped) {
				$last = if (stripped.starts_with("└─ ")) stripped.drop_prefix("└─ ") else stripped
			}
		}
		if $last.is_empty() {
			{ text: "", prompt_tokens: Err(Unknown), generated_tokens: Err(Unknown) }
		} else {
			before_out = Str.split_on($last, " out · ").first() ?? ""
			parts = Str.split_on(before_out, " in · ")
			(prompt, generated) =
				if parts.len() >= 2 {
					(parse_count(parts.get(0) ?? ""), parse_count(parts.get(1) ?? ""))
				} else {
					(Err(Unknown), parse_count(before_out))
				}
			{
				text: $last,
				prompt_tokens: prompt,
				generated_tokens: generated,
			}
		}
	}
}

## A marker found at a byte offset, with its byte length.
MarkerHit : { kind : Parse.Marker, len : U64 }

esc = "\u(1b)"

prompt_marker = "${esc}[33m›${esc}[0m ".to_utf8()

approve_marker = "${esc}[33m◌ allow?${esc}[0m ".to_utf8()

why_marker = "${esc}[33m◌ why deny?${esc}[0m ".to_utf8()

doing_tools : List((Str, Str))
doing_tools = [
	("reading", "read_file"),
	("listing", "list_dir"),
	("searching", "grep"),
	("finding", "find_path"),
	("writing", "write_file"),
	("editing", "edit_file"),
	("deleting", "delete_path"),
	("moving", "move_path"),
	("running", "run_command"),
]

verb_tools : List((Str, Str))
verb_tools = [
	("read", "read_file"),
	("list", "list_dir"),
	("search", "grep"),
	("find", "find_path"),
	("write", "write_file"),
	("edit", "edit_file"),
	("delete", "delete_path"),
	("move", "move_path"),
	("run", "run_command"),
]

ignored_prefixes : List(Str)
ignored_prefixes = [
	"▸ ",
	"│ ",
	"◌ ",
	"◇ ",
	"└─ ",
	"waiting…",
	"thinking…",
	"reading prompt",
	"running ·",
	"thought for",
	"thinking for",
	"thought ",
	"Interrupted.",
	"Stopped:",
	"allow?",
	"why deny?",
]

## Where the ANSI control sequence starting at `start` ends (its final byte).
csi_end : List(U8), U64 -> U64
csi_end = |bytes, start| {
	var $i = start
	var $done = False
	while !$done and $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if b >= 64 and b <= 126 {
			$done = True
		} else {
			$i = $i + 1
		}
	}
	$i
}

## Where an OSC sequence starting at `start` ends, past its BEL or ST terminator.
osc_end : List(U8), U64 -> U64
osc_end = |bytes, start| {
	var $i = start
	var $done = False
	while !$done and $i < bytes.len() {
		b = bytes.get($i) ?? 0
		if b == 7 {
			$done = True
			$i = $i + 1
		} else if b == 27 and $i + 1 < bytes.len() and (bytes.get($i + 1) ?? 0) == 92 {
			$done = True
			$i = $i + 2
		} else {
			$i = $i + 1
		}
	}
	$i
}

marker_at : List(U8), U64 -> Try(MarkerHit, [None])
marker_at = |bytes, at| {
	if starts_at(bytes, at, prompt_marker) {
		Ok({ kind: Prompt, len: prompt_marker.len() })
	} else if starts_at(bytes, at, approve_marker) {
		Ok({ kind: Approve, len: approve_marker.len() })
	} else if starts_at(bytes, at, why_marker) {
		Ok({ kind: Why, len: why_marker.len() })
	} else {
		Err(None)
	}
}

starts_at : List(U8), U64, List(U8) -> Bool
starts_at = |bytes, at, pattern| {
	if at + pattern.len() > bytes.len() {
		return False
	}
	var $j = 0.U64
	var $ok = True
	while $j < pattern.len() and $ok {
		if (bytes.get(at + $j) ?? 0) != (pattern.get($j) ?? 1) {
			$ok = False
		}
		$j = $j + 1
	}
	$ok
}

started_in : Str -> Try(Parse.Action, [None])
started_in = |line| {
	for (doing, tool) in doing_tools {
		prefix = "▸ ${doing} "
		if line.starts_with(prefix) {
			return Ok({
				tool,
				detail: line.drop_prefix(prefix).trim(),
				approved: True,
			})
		}
	}
	Err(None)
}

preview_in : Str, Bool -> Try(Parse.Action, [None])
preview_in = |line, approved| {
	for (verb, tool) in verb_tools {
		prefix = "▸ ${verb} "
		if line.starts_with(prefix) {
			return Ok({
				tool,
				detail: line.drop_prefix(prefix).trim(),
				approved,
			})
		}
	}
	Err(None)
}

ignored_line : Str -> Bool
ignored_line = |stripped|
	ignored_prefixes.keep_if(|prefix| stripped.starts_with(prefix)).len() > 0

is_usage_line : Str -> Bool
is_usage_line = |stripped|
	stripped.contains(" out · ") and stripped.contains(" · ctx ")

parse_count : Str -> Try(U64, [Unknown])
parse_count = |raw| {
	text = raw.trim()
	if text.is_empty() {
		return Err(Unknown)
	}
	if text.ends_with("k") {
		number = text.drop_suffix("k")
		parts = Str.split_on(number, ".")
		whole = match U64.from_str(parts.get(0) ?? "") {
			Ok(n) => n
			Err(_) => return Err(Unknown)
		}
		if parts.len() < 2 {
			return Ok(whole * 1000)
		}
		fraction = parts.get(1) ?? ""
		digits = fraction.count_utf8_bytes()
		frac = match U64.from_str(fraction) {
			Ok(n) => n
			Err(_) => return Err(Unknown)
		}
		Ok(whole * 1000 + frac * 1000 // power10(digits))
	} else {
		match U64.from_str(text) {
			Ok(n) => Ok(n)
			Err(_) => Err(Unknown)
		}
	}
}

power10 : U64 -> U64
power10 = |digits| {
	var $value = 1.U64
	var $i = 0.U64
	while $i < digits {
		$value = $value * 10
		$i = $i + 1
	}
	$value
}

# Tests

prompt_text = "${esc}[33m›${esc}[0m "

sample_turn = Str.join_with(
	[
		"",
		"◌ waiting…",
		"◇ thought for 1s · 12 tokens",
		"",
		"▸ reading src/a.txt  1 line",
		"",
		"◇ thought for 2s · 30 tokens",
		"",
		"zebra-42",
		"",
		"└─ 1.9k in · 111 out · 12.0 tok/s · 31s · ctx █░░░░░░░░░ 4% of 32.8k",
	],
	"\n",
)

expect {
	match Parse.find_marker("before ${prompt_text}after".to_utf8()) {
		Ok(found) =>
			found.kind == Prompt
				and Str.from_utf8_lossy(found.before) == "before "
				and Str.from_utf8_lossy(found.after) == "after"
		Err(_) => False
	}
}

expect {
	approve = "${esc}[33m◌ allow?${esc}[0m "
	match Parse.find_marker("x".concat(approve).concat("y").to_utf8()) {
		Ok(found) => found.kind == Approve and Str.from_utf8_lossy(found.before) == "x"
		Err(_) => False
	}
}

expect Parse.find_marker("plain output".to_utf8()) == Err(None)

expect Parse.clean("a\r\u(1b)[2Kb\nc".to_utf8()) == "b\nc"

expect Parse.clean("\u(1b)[2mold\u(1b)[0m\r\u(1b)[2Knew\n".to_utf8()) == "new"

expect Parse.clean("prompt\u(1b)[1A\r\u(1b)[2Knext\n".to_utf8()) == "next"

expect Parse.clean("a\u(1b)]0;title\u(07)b".to_utf8()) == "ab"

expect {
	actions = Parse.parse_started(sample_turn)
	actions == [{ tool: "read_file", detail: "src/a.txt  1 line", approved: True }]
}

expect {
	preview = "▸ edit src/greet.txt\n│ Refused message\n▸ edit src/greet.txt:1\n│ - Hello\n│ + Hi"
	Parse.parse_preview_action(preview, True)
		== Ok({ tool: "edit_file", detail: "src/greet.txt:1", approved: True })
}

expect {
	preview = "▸ run python sum.py\n"
	Parse.parse_preview_action(preview, True)
		== Ok({ tool: "run_command", detail: "python sum.py", approved: True })
}

expect Parse.extract_answer(sample_turn) == "zebra-42"

expect Parse.extract_answer("◇ thought for 1s · 10 tokens\n\npong\n\n└─ 1.3k in · 41 out · 12.0 tok/s · 21s · ctx ██████████ 4% of 32.8k") == "pong"

expect {
	usage = Parse.parse_usage(sample_turn)
	usage.prompt_tokens == Ok(1900) and usage.generated_tokens == Ok(111)
}

expect {
	usage = Parse.parse_usage("20 out · 16.7 tok/s · 2m 05s · ctx 842")
	usage.prompt_tokens == Err(Unknown) and usage.generated_tokens == Ok(20)
}

expect Parse.parse_usage("no usage here").prompt_tokens == Err(Unknown)
