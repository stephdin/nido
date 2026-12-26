import ./Text
import ./Tool

## A long list for the model, one page per call: the `offset` argument, the
## page with a note on how to go on, and an offset past the end.
Page :: [].{

	## The 0-based `offset` argument; missing or negative starts at 0.
	offset : Tool.Optional(Tool.IntArg) -> U64
	offset = |argument|
		match Tool.optional_int(argument) {
			Ok(n) if n > 0 => n.to_u64_try() ?? 0
			_ => 0
		}

	## The lines from `offset` on, one per line. If more follow, a note says
	## where: `[Showing matches 1–50 of 312. Use offset: 50.]`.
	show : {
		noun : Str,
		lines : List(Str),
		offset : U64,
		total : U64,
	} -> Str
	show = |page| {
		text = Str.join_with(page.lines, "\n")
		last = page.offset + page.lines.len()
		if last >= page.total {
			return text
		}
		span = "${(page.offset + 1).to_str()}–${last.to_str()} of ${page.total.to_str()}"
		"${text}\n[Showing ${page.noun} ${span}. Use offset: ${last.to_str()}.]"
	}

	## `found`, a sentence with the total, then that `offset` is past it.
	past_end : Str, U64 -> Str
	past_end = |found, start| "${found} offset ${start.to_str()} is past the end."
}

# Tests

expect Page.offset(Err(Missing)) == 0

expect Page.offset(Ok(Err(Null))) == 0

expect Page.show({ noun: "matches", lines: ["a", "b"], offset: 0, total: 2 }) == "a\nb"

expect Page.show({ noun: "matches", lines: ["c", "d"], offset: 2, total: 5 }) == "c\nd\n[Showing matches 3–4 of 5. Use offset: 4.]"

expect Page.past_end("Found 3 matches for x.", 9) == "Found 3 matches for x. offset 9 is past the end."
