## ANSI escape codes. nido only appends output, so these are all it needs.
Ansi :: [].{

	## Clear the screen, then move the cursor to the top-left.
	clear_screen : Str
	clear_screen = "\u(1b)[2J\u(1b)[H"

	## Move to the start of the line and erase it.
	clear_line : Str
	clear_line = "\r\u(1b)[2K"

	## Move the cursor up one line.
	up : Str
	up = "\u(1b)[1A"

	## Move up one line, then clear it: erase the line just ended.
	clear_above : Str
	clear_above = "${up}${clear_line}"

	## Set the terminal window title with an OSC sequence.
	title : Str -> Str
	title = |text| "\u(1b)]0;${text}\u(07)"

	bold : Str -> Str
	bold = |text| "\u(1b)[1m${text}\u(1b)[0m"

	yellow : Str -> Str
	yellow = |text| "\u(1b)[33m${text}\u(1b)[0m"

	red : Str -> Str
	red = |text| "\u(1b)[31m${text}\u(1b)[0m"

	green : Str -> Str
	green = |text| "\u(1b)[32m${text}\u(1b)[0m"

	dim : Str -> Str
	dim = |text| "\u(1b)[2m${text}\u(1b)[0m"
}

# Tests

expect Ansi.clear_above == "${Ansi.up}${Ansi.clear_line}"

expect Ansi.title("nido") == "\u(1b)]0;nido\u(07)"
