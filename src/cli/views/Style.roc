import ./Ansi

## How everything nido prints looks: the accent color, the glyphs, the spacing of
## a block and the alignment of a list. Pure; `Ansi` has the codes.
Style :: [].{

	## The highlight color, shared by every view.
	accent : Str -> Str
	accent = Ansi.yellow

	## The dim rail before a line of tool output.
	rail : Str
	rail = "${Ansi.dim("│")} "

	## `◌` and a lead in the accent color: a status that is still going on.
	going : Str -> Str
	going = |lead| accent("◌ ${lead}")

	## A status line replacing the current line: `◌` and `lead` in the accent
	## color, then pre-styled `rest`.
	busy_line : Str, Str -> Str
	busy_line = |lead, rest| Ansi.clear_line.concat(going(lead)).concat(rest)

	## A message on its own: a blank line before, the end of the line after.
	## Everything nido prints is spaced this way, the prompt too.
	block : Str -> Str
	block = |text| "\n${text}\n"

	## Replaces the line the cursor is on with dim text: a status like `waiting…`,
	## or the sentence that ends one.
	status_line : Str -> Str
	status_line = |text| Ansi.clear_line.concat(Ansi.dim(text))

	## The name on its own, replacing the status line: before the picker, or
	## above the message when no server answers.
	nido : Str
	nido = "${Ansi.clear_line}${Ansi.bold("nido")}"

	dot : Str
	dot = Ansi.dim(" · ")

	## `nido · text`: the name and what is going on.
	heading : Str -> Str
	heading = |text| "${Ansi.bold("nido")}${dot}${text}"

	widest : List(Str) -> U64
	widest = |texts| {
		var $width = 0.U64
		for text in texts {
			$width = if (text.count_utf8_bytes() > $width) text.count_utf8_bytes() else $width
		}
		$width
	}

	pad_left : Str, U64 -> Str
	pad_left = |text, width| "${Str.repeat(" ", width - text.count_utf8_bytes())}${text}"

	pad_right : Str, U64 -> Str
	pad_right = |text, width| "${text}${Str.repeat(" ", width - text.count_utf8_bytes())}"
}

# Tests

expect Style.rail == "${Ansi.dim("│")} "

expect Style.busy_line("thinking…", "") == "${Ansi.clear_line}${Style.accent("◌ thinking…")}"

expect Style.block("Saved.") == "\nSaved.\n"
