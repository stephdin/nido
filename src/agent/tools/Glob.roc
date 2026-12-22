## Glob matching for project paths: `**` is any folders, `*` stays in one
## name, and `?` is one character. Pure.
Glob :: [].{

	## Whether project path `path` matches glob `pattern`, with `/` separators.
	matches : Str, Str -> Bool
	matches = |pattern, path| {
		pattern_segments = segments(pattern)
		path_segments = segments(path)
		match_segments(pattern_segments, path_segments)
	}
}

## Split a path or pattern on `/`, dropping empty and `.` segments.
segments : Str -> List(Str)
segments = |text|
	Str.split_on(Str.replace_each(text, "\\", "/"), "/")
		.keep_if(|segment| segment != "" and segment != ".")

## Match whole segments; `**` matches zero or more path segments.
match_segments : List(Str), List(Str) -> Bool
match_segments = |pattern, path|
	match pattern.first() {
		Err(_) => path.is_empty()
		Ok(segment) if segment == "**" => {
			rest = pattern.drop_first(1)
			if match_segments(rest, path) {
				True
			} else if path.is_empty() {
				False
			} else {
				match_segments(pattern, path.drop_first(1))
			}
		}
		Ok(segment) =>
			match path.first() {
				Err(_) => False
				Ok(name) =>
					match_segment(segment.to_utf8(), name.to_utf8())
						and match_segments(pattern.drop_first(1), path.drop_first(1))
			}
	}

## Match one name against a segment pattern: `*` is any characters inside
## the segment, and `?` is one Unicode character.
match_segment : List(U8), List(U8) -> Bool
match_segment = |pattern, text|
	match pattern.first() {
		Err(_) => text.is_empty()
		Ok(byte) if byte == '*' => {
			rest = pattern.drop_first(1)
			if match_segment(rest, text) {
				True
			} else if text.is_empty() {
				False
			} else {
				match_segment(pattern, text.drop_first(char_width(text.first() ?? 0)))
			}
		}
		Ok(byte) if byte == '?' =>
			match text.first() {
				Err(_) => False
				Ok(first) => {
					width = char_width(first)
					match_segment(pattern.drop_first(1), text.drop_first(width))
				}
			}
		Ok(byte) =>
			match text.first() {
				Err(_) => False
				Ok(first) =>
					if first == byte {
						match_segment(pattern.drop_first(1), text.drop_first(1))
					} else {
						False
					}
			}
	}

## How many bytes the first byte of a UTF-8 character starts.
char_width : U8 -> U64
char_width = |byte|
	if byte < 0x80 {
		1
	} else if byte < 0xE0 {
		2
	} else if byte < 0xF0 {
		3
	} else {
		4
	}

# Tests

expect Glob.matches("**/*.roc", "src/main.roc")

# `**` matches zero folders too.
expect Glob.matches("**/*.roc", "main.roc")

expect Glob.matches("src/**/*.roc", "src/a.roc")

expect Glob.matches("src/**/*.roc", "src/cli/a.roc")

expect Glob.matches("**/*.roc", "src/cli/a.roc")

# `*` does not cross `/`.
expect Glob.matches("*.roc", "a.roc")

expect !Glob.matches("*.roc", "src/a.roc")

expect !Glob.matches("src/*", "src/a/b.roc")

expect Glob.matches("src/*", "src/a.roc")

# `?` is one character, not one byte.
expect Glob.matches("src/?.roc", "src/a.roc")

expect !Glob.matches("src/?.roc", "src/ab.roc")

expect Glob.matches("src/?.roc", "src/é.roc")

expect Glob.matches("src/a?c", "src/abc")

expect Glob.matches("**/test.roc", "a/b/test.roc")

expect Glob.matches("src/**", "src/a/b.roc")

expect Glob.matches("src/a", "src/a")

expect !Glob.matches("src/a", "src/b")

expect Glob.matches("src\\*.roc", "src/a.roc")

expect !Glob.matches("**/*.roc", "src/a.txt")
