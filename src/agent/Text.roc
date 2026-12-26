## A text's lines and its size: splitting, counting, shortening and comparing.
## Nothing here knows what the text is about.
Text :: [].{

	## The text with `\n` line endings only.
	lf : Str -> Str
	lf = |text| Str.replace_each(text, "\r\n", "\n")

	## The text with `\r\n` line endings only.
	crlf : Str -> Str
	crlf = |text| Str.replace_each(lf(text), "\n", "\r\n")

	## The lines without their endings. A final newline leaves an empty last one.
	lines : Str -> List(Str)
	lines = |text| Str.split_on(lf(text), "\n")

	## Lines in a text; a final newline doesn't start another one.
	line_count : Str -> U64
	line_count = |text|
		if text.is_empty() {
			0
		} else {
			parts = Str.split_on(text, "\n").len()
			if (text.ends_with("\n")) parts - 1 else parts
		}

	## `1 file`, `12 files`: a count with its noun, for one and for more.
	counted : U64, Str, Str -> Str
	counted = |n, one, many| "${n.to_str()} ${if (n == 1) one else many}"

	## `1 line`, `12 lines`.
	counted_lines : U64 -> Str
	counted_lines = |n| counted(n, "line", "lines")

	## At most `max` bytes, cut at a character; `…` means it was cut.
	shorten : Str, U64 -> Str
	shorten = |text, max|
		if text.count_utf8_bytes() <= max {
			text
		} else {
			"${Str.from_utf8_lossy(text.to_utf8().take_first(max)).drop_suffix("\u(fffd)")}…"
		}

	## Unicode characters, counting UTF-8 leading bytes, not continuation bytes.
	char_count : Str -> U64
	char_count = |text| {
		var $count = 0.U64
		for byte in text.to_utf8() {
			if byte < 0x80 or byte >= 0xC0 {
				$count = $count + 1
			}
		}
		$count
	}

	## At most `max` Unicode characters, never splitting one.
	take_chars : Str, U64 -> Str
	take_chars = |text, max| {
		var $seen = 0.U64
		var $bytes = 0.U64
		var $done = False
		for byte in text.to_utf8() {
			if !$done and (byte < 0x80 or byte >= 0xC0) {
				if $seen == max {
					$done = True
				} else {
					$seen = $seen + 1
					$bytes = $bytes + 1
				}
			} else if !$done and $seen > 0 {
				$bytes = $bytes + 1
			}
		}
		Str.from_utf8_lossy(text.to_utf8().take_first($bytes))
	}

	## Byte-order comparison of two texts, for sorting.
	compare : Str, Str -> [Before, Same, After]
	compare = |a, b| {
		left = a.to_utf8()
		right = b.to_utf8()
		limit = if (left.len() < right.len()) left.len() else right.len()
		var $i = 0.U64
		var $result = Same
		var $done = False
		while $i < limit and !$done {
			left_byte = left.get($i) ?? 0
			right_byte = right.get($i) ?? 0
			if left_byte < right_byte {
				$result = Before
				$done = True
			} else if left_byte > right_byte {
				$result = After
				$done = True
			}
			$i = $i + 1
		}
		if $done {
			$result
		} else if left.len() < right.len() {
			Before
		} else if left.len() > right.len() {
			After
		} else {
			Same
		}
	}
}

# Tests

expect Text.lf("a\r\nb\n") == "a\nb\n"

# Endings that are already `\r\n` are not doubled.
expect Text.crlf("a\r\nb\n") == "a\r\nb\r\n"

expect Text.lines("a\r\nb\n") == ["a", "b", ""]

expect Text.line_count("") == 0

expect Text.line_count("a") == 1

expect Text.line_count("a\nb\n") == 2

expect Text.line_count("a\n\n") == 2

expect Text.line_count("a\r\nb") == 2

expect Text.counted(1, "entry", "entries") == "1 entry"

expect Text.counted(0, "entry", "entries") == "0 entries"

expect Text.counted_lines(12) == "12 lines"

expect Text.shorten("abcdef", 3) == "abc…"

expect Text.shorten("abc", 3) == "abc"

# A cut inside a multi-byte character drops the whole character.
expect Text.shorten("üü", 3) == "ü…"

expect Text.char_count("aé😀") == 3

expect Text.take_chars("aé😀", 2) == "aé"

expect Text.compare("a", "b") == Before

expect Text.compare("b", "a") == After

expect Text.compare("a", "a") == Same

expect Text.compare("a", "aa") == Before
