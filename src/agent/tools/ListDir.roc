import ../Tool

## The `list_dir` tool: its entry in `Tools.all`, the argument check and
## the sorted, paged text for the model.
ListDir :: [].{

	## One entry of a directory: its name (no folder) and its kind.
	Entry : { name : Str, is_dir : Bool }

	## What `Tools.Files.list_dir!` returns.
	Outcome : Try(List(Entry), [NotFound, NotADirectory, Other(Str)])

	## A checked listing: the directory and the 0-based entry to start at.
	Checked : {
		path : Str,
		offset : U64,
	}

	## Its entry in `Tools.all`.
	tool : Tool.Spec
	tool = {
		name,
		purpose: "list folders",
		verb: "list",
		doing: "listing",
		default: Allow,
		definition: Json.to_str({
			type: "function",
			function: {
				name,
				description: Tool.sentences([
					"List the files and folders in a project directory.",
					"Use . for the project root.",
					"Folders come first, then files, each alphabetical.",
					"Listings over 200 entries are paged; use offset to see more.",
				]),
				parameters: {
					type: "object",
					properties: {
						path: dir_path,
						offset: Tool.integer("Entry to start at, 0-based. Defaults to 0."),
					},
					required: ["path"],
				},
			},
		}),
	}

	## The directory to list (`.` if none is given) and where to start, or the
	## message for the model.
	parse : Str -> Try(Checked, Str)
	parse = |arguments| {
		invalid = "Invalid arguments for list_dir. Send {\"path\": \"<directory>\"}."
		args : {
			path : Try(Str, [Missing]),
			offset : Tool.Optional(Tool.IntArg),
		}
		args =
			match Json.parse(arguments) {
				Ok(a) => a
				Err(_) => return Err(invalid)
			}
		raw_path =
			match args.path {
				Ok(path) => path
				Err(Missing) => ""
			}
		path =
			if raw_path.trim().is_empty() {
				"."
			} else {
				Tool.check_path(raw_path)?
			}
		offset =
			match Tool.optional_int(args.offset) {
				Ok(n) if n > 0 => n.to_u64_try() ?? 0
				_ => 0
			}
		Ok({ path, offset })
	}

	## The text the model gets back: folders first (ending in /), then files,
	## one path per line, sorted and paged by 200.
	result : Checked, Outcome -> Str
	result = |listing, outcome|
		match outcome {
			Ok([]) => "The directory ${listing.path} is empty."
			Ok(entries) => {
				sorted = sort_entries(entries)
				total = sorted.len()
				if listing.offset >= total {
					return past_end(listing.path, total, listing.offset)
				}
				kept = sorted.drop_first(listing.offset).take_first(max_entries)
				prefix = dir_prefix(listing.path)
				lines =
					kept.map(
						|e| {
							if e.is_dir {
								"${prefix}${e.name}/"
							} else {
								"${prefix}${e.name}"
							}
						},
					)
				text = Str.join_with(lines, "\n")
				if total - listing.offset <= max_entries {
					text
				} else {
					first = listing.offset + 1
					last = listing.offset + kept.len()
					"${text}\n${page_note(first, last, total)}"
				}
			}
			Err(NotFound) => "Directory not found: ${listing.path}."
			Err(NotADirectory) => not_a_directory(listing.path)
			Err(Other(message)) => "Could not list ${listing.path}: ${message}."
		}

	## A few words for the user about how it went, like `9 entries`.
	note : Outcome -> Str
	note = |outcome|
		match outcome {
			Ok([]) => "empty"
			Ok(entries) => count(entries.len())
			Err(NotFound) => "not found"
			Err(NotADirectory) => "a file"
			Err(Other(message)) => "could not list: ${message}"
		}
}

name : Str
name = "list_dir"

dir_path : { type : Str, description : Str }
dir_path = Tool.string("Directory path relative to the project root, like . or src.")

## Listings longer than this are paged with `offset`.
max_entries : U64
max_entries = 200

## `1 entry` or `12 entries`: for notes and out-of-range sentences.
count : U64 -> Str
count = |n| if (n == 1) "1 entry" else "${n.to_str()} entries"

past_end : Str, U64, U64 -> Str
past_end = |path, total, offset|
	"Directory ${path} has ${count(total)}. offset ${offset.to_str()} is past the end."

not_a_directory : Str -> Str
not_a_directory = |path| "${path} is a file, not a directory. Use read_file to read it."

page_note : U64, U64, U64 -> Str
page_note = |first, last, total| {
	next = last.to_str()
	span = "${first.to_str()}–${last.to_str()} of ${total.to_str()}"
	"[Showing entries ${span}. Use offset: ${next}.]"
}

## Folders first, then files, each alphabetically ignoring ASCII case.
sort_entries : List(Entry) -> List(Entry)
sort_entries = |entries|
	entries.sort_with(
		|a, b| {
			if a.is_dir and !b.is_dir {
				Before
			} else if !a.is_dir and b.is_dir {
				After
			} else {
				compare_names(a.name, b.name)
			}
		},
	)

compare_names : Str, Str -> [Before, Same, After]
compare_names = |a, b|
	match compare_bytes(a.with_ascii_lowercased(), b.with_ascii_lowercased()) {
		Same => compare_bytes(a, b)
		other => other
	}

compare_bytes : Str, Str -> [Before, Same, After]
compare_bytes = |a, b| {
	left = a.to_utf8()
	right = b.to_utf8()
	limit = if (left.len() < right.len()) left.len() else right.len()
	var $i = 0.U64
	var $result = Same
	var $done = False
	while $i < limit and !$done {
		l = left.get($i) ?? 0
		r = right.get($i) ?? 0
		if l < r {
			$result = Before
			$done = True
		} else if l > r {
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

## What goes before each name: nothing for the root, else `path/`.
dir_prefix : Str -> Str
dir_prefix = |path| {
	normalized = Str.replace_each(path, "\\", "/")
	if normalized == "." or normalized == "./" {
		return ""
	}
	if (normalized.ends_with("/")) normalized else "${normalized}/"
}

# Tests

at = |path, offset| { path, offset }

# The numbers from 1 to `n`, one per line.
files = |n| {
	var $entries = []
	var $i = 0.U64
	while $i < n {
		$entries = $entries.append({ name: "f${$i.to_str()}", is_dir: False })
		$i = $i + 1
	}
	$entries
}

expect ListDir.parse("{\"path\":\"src\"}") == Ok(at("src", 0))

expect ListDir.parse("{}") == Ok(at(".", 0))

expect ListDir.parse("{\"path\":\"src\",\"offset\":5}") == Ok(at("src", 5))

# Numbers may be sent as strings, and negative offsets clamp to 0.
expect ListDir.parse("{\"path\":\"src\",\"offset\":\"5\"}") == Ok(at("src", 5))

expect ListDir.parse("{\"path\":\"src\",\"offset\":-5}") == Ok(at("src", 0))

expect ListDir.parse("{\"path\":\"src\",\"offset\":null}") == Ok(at("src", 0))

expect ListDir.parse("{\"path\":\"..\"}").is_err()

expect ListDir.parse("not json") == Err("Invalid arguments for list_dir. Send {\"path\": \"<directory>\"}.")

# Folders first, then files, each alphabetical ignoring case.
expect ListDir.result(
	at(".", 0),
	Ok([
		{ name: "notes.txt", is_dir: False },
		{ name: "src", is_dir: True },
		{ name: "a.roc", is_dir: False },
		{ name: "Docs", is_dir: True },
	]),
) == "Docs/\nsrc/\na.roc\nnotes.txt"

expect ListDir.result(at(".", 0), Ok([{ name: "nido.conf", is_dir: False }, { name: "src", is_dir: True }])) == "src/\nnido.conf"

expect ListDir.result(at("src\\cli", 0), Ok([{ name: "View.roc", is_dir: False }])) == "src/cli/View.roc"

expect ListDir.result(at("src/", 0), Ok([{ name: "cli", is_dir: True }])) == "src/cli/"

expect ListDir.result(at("src", 0), Ok([])) == "The directory src is empty."

expect ListDir.result(at("x", 0), Err(NotFound)) == "Directory not found: x."

expect ListDir.result(at("a.roc", 0), Err(NotADirectory)) == "a.roc is a file, not a directory. Use read_file to read it."

# Offset skips entries; offset past the end gets a sentence with the total.
expect ListDir.result(
	at(".", 2),
	Ok([
		{ name: "a", is_dir: True },
		{ name: "b", is_dir: False },
		{ name: "c", is_dir: False },
		{ name: "d", is_dir: False },
	]),
) == "c\nd"

expect ListDir.result(at("src", 5), Ok([{ name: "a", is_dir: True }, { name: "b", is_dir: False }, { name: "c", is_dir: False }])) == "Directory src has 3 entries. offset 5 is past the end."

expect ListDir.result(at("src", 2), Ok([{ name: "a", is_dir: False }, { name: "b", is_dir: False }])) == "Directory src has 2 entries. offset 2 is past the end."

# More than 200 entries are paged, with a note and where to continue.
expect {
	listing = files(201)
	first = ListDir.result(at(".", 0), Ok(listing))
	first.ends_with("[Showing entries 1–200 of 201. Use offset: 200.]")
}

expect {
	listing = files(201)
	rest = ListDir.result(at(".", 200), Ok(listing))
	Str.split_on(rest, "\n").len() == 1 and !rest.contains("[Showing")
}

# 201 entries paged from the middle.
expect {
	listing = files(401)
	page = ListDir.result(at(".", 200), Ok(listing))
	page.ends_with("[Showing entries 201–400 of 401. Use offset: 400.]")
}

expect ListDir.note(Ok([{ name: "a", is_dir: False }, { name: "b", is_dir: True }])) == "2 entries"

expect ListDir.note(Ok([{ name: "a", is_dir: False }])) == "1 entry"

expect ListDir.note(Ok([])) == "empty"
