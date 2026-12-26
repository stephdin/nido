## A recording as text to compare: control codes made visible, and what differs
## between two runs replaced by a placeholder. Pure.
Recording :: [].{

	## What a run can't know beforehand: its folder and the fake server's port.
	Place : {
		folder : Str,
		port : Str,
	}

	## Nido's output as the recording keeps it.
	settle : Place, Str -> Str
	settle = |place, text|
		text
			|> Str.replace_each(place.folder, "<folder>")
			|> Str.replace_each("127.0.0.1:${place.port}", "127.0.0.1:<port>")
			|> hide_start
			|> hide_seconds
			|> Str.replace_each("\u(1b)", "␛")
			|> Str.replace_each("\u(07)", "␇")
			|> Str.replace_each("\r", "␍")

	## The first line where two recordings part, from 1, with both sides.
	Difference : {
		line : U64,
		expected : Str,
		actual : Str,
	}

	compare : Str, Str -> Try({}, [Differs(Difference)])
	compare = |expected, actual| {
		if expected == actual {
			return Ok({})
		}
		before = Str.split_on(expected, "\n")
		after = Str.split_on(actual, "\n")
		var $i = 0.U64
		while before.get($i).is_ok() and before.get($i) == after.get($i) {
			$i = $i + 1
		}
		Err(
			Differs({
				line: $i + 1,
				expected: before.get($i) ?? end,
				actual: after.get($i) ?? end,
			}),
		)
	}
}

end : Str
end = "<the recording ends>"

## The start time in the system prompt.
hide_start : Str -> Str
hide_start = |text| {
	lead = "The conversation started at "
	parts = Str.split_on(text, lead)
	rest = parts.drop_first(1).map(
		|part| {
			time = Str.split_on(part, " (UTC)").first() ?? ""
			"<time>${part.drop_prefix(time)}"
		},
	)
	Str.join_with([parts.first() ?? ""].concat(rest), lead)
}

## A count of seconds on its own, `12s`, becomes `<n>s`.
hide_seconds : Str -> Str
hide_seconds = |text| {
	var $out = []
	var $digits = []
	var $word = False
	for byte in text.to_utf8() {
		if is_digit(byte) and !$word {
			$digits = $digits.append(byte)
		} else {
			if !$digits.is_empty() and byte == 's' {
				$out = $out.concat("<n>".to_utf8())
			} else {
				$out = $out.concat($digits)
			}
			$digits = []
			$out = $out.append(byte)
			$word = is_digit(byte) or is_letter(byte) or byte == '.'
		}
	}
	Str.from_utf8_lossy($out.concat($digits))
}

is_digit : U8 -> Bool
is_digit = |byte| byte >= '0' and byte <= '9'

is_letter : U8 -> Bool
is_letter = |byte| (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')

# Tests

place : Recording.Place
place = { folder: "C:\\tmp\\x", port: "5123" }

expect Recording.settle(place, "at 127.0.0.1:5123 in C:\\tmp\\x") == "at 127.0.0.1:<port> in <folder>"

expect Recording.settle(place, "\r\u(1b)[2K") == "␍␛[2K"

expect
	Recording.settle(place, "The conversation started at 2026-12-26T09:30:00Z (UTC).\nx")
		== "The conversation started at <time> (UTC).\nx"

expect hide_seconds("in 12s · 3 of 20 · 14.7 tok/s") == "in <n>s · 3 of 20 · 14.7 tok/s"

expect hide_seconds("models 2 v1s 7") == "models 2 v1s 7"

expect Recording.compare("a\nb", "a\nb") == Ok({})

expect Recording.compare("a\nb", "a\nc") == Err(Differs({ line: 2, expected: "b", actual: "c" }))

expect Recording.compare("a", "a\nc") == Err(Differs({ line: 2, expected: end, actual: "c" }))
