## Paths inside the project: their segments, which ones a tool may use, and how
## two of them relate. Pure; the adapter also checks where links lead.
ProjectPath :: [].{

	## The names between `/` or `\`, without empty and `.` ones.
	segments : Str -> List(Str)
	segments = |path|
		Str.split_on(Str.replace_each(path, "\\", "/"), "/")
			.keep_if(|segment| segment != "" and segment != ".")

	## The path as its segments joined by `/`; the project root is empty.
	relative : Str -> Str
	relative = |path| Str.join_with(segments(path), "/")

	## Whether two paths name the same file, like `./a.roc` and `a.roc`.
	same : Str, Str -> Bool
	same = |left, right| segments(left) == segments(right)

	## Whether `path` lies inside the folder `folder`, not the folder itself.
	inside : Str, Str -> Bool
	inside = |folder, path| {
		prefix = segments(folder)
		target = segments(path)
		if prefix.is_empty() or target.len() <= prefix.len() {
			False
		} else {
			target.take_first(prefix.len()) == prefix
		}
	}

	## Whether a file or folder on the path has this lowercase name, in any case.
	contains : Str, Str -> Bool
	contains = |path, name| lowercased(path).contains(name)

	## Whether `path` is the project root's `.env`; a nested one is not nido's.
	is_root_env : Str -> Bool
	is_root_env = |path| lowercased(path) == [".env"]

	## Why the root `.env` is refused.
	env_refused : Str
	env_refused = "Path not allowed: .env is nido's own environment."

	## Only paths inside the project: no absolute paths, drive letters, `~` or `..`.
	## Paths come back with `/`; `Err` holds the message for the model.
	check : Str -> Try(Str, Str)
	check = |path| {
		trimmed = path.trim()
		if trimmed.is_empty() {
			return Err("The path is empty. Give a file path like src/main.roc.")
		}

		normalized = Str.replace_each(trimmed, "\\", "/")
		rooted = trimmed.starts_with("/") or trimmed.starts_with("\\") or trimmed.starts_with("~")
		absolute = rooted or trimmed.contains(":")
		if absolute or segments(normalized).contains("..") {
			return Err(
				"Path not allowed: ${trimmed}. Use a path inside the project, like src/main.roc.",
			)
		}
		if is_root_env(normalized) {
			return Err(env_refused)
		}

		Ok(normalized)
	}

	## Like `check`, for tools that change files: also nothing inside `.git`
	## and not `nido.conf`, so the model can't change its own configuration.
	check_writable : Str -> Try(Str, Str)
	check_writable = |path| {
		checked = check(path)?
		parts = lowercased(checked)
		if parts.is_empty() {
			return Err("Path not allowed: ${checked}. Use a path inside the project.")
		}
		if parts.first() == Ok(".git") {
			return Err("Path not allowed: ${checked}. Files inside .git are off-limits.")
		}
		if parts == ["nido.conf"] {
			return Err("Path not allowed: nido.conf is nido's own configuration.")
		}
		is_sessions =
			parts == ["sessions.db"]
				or parts == ["sessions.db-wal"]
				or parts == ["sessions.db-shm"]
		if is_sessions {
			return Err("Path not allowed: ${checked} is nido's session database.")
		}
		Ok(checked)
	}
}

lowercased : Str -> List(Str)
lowercased = |path|
	ProjectPath.segments(path).map(|segment| segment.with_ascii_lowercased())

# Tests

expect ProjectPath.relative("src\\cli") == "src/cli"

expect ProjectPath.relative("./src/") == "src"

expect ProjectPath.relative(".") == ""

expect ProjectPath.is_root_env("./.env")

expect !ProjectPath.is_root_env("docs/.env")

expect ProjectPath.relative("./src/a.roc") == "src/a.roc"

expect ProjectPath.relative("src\\a.roc") == "src/a.roc"

expect ProjectPath.same("./src/a.roc", "src\\a.roc")

expect !ProjectPath.same("src/a.roc", "src/A.roc")

expect ProjectPath.inside("src", "src/sub")

expect !ProjectPath.inside("src", "src")

expect !ProjectPath.inside("src", "src2/sub")

expect ProjectPath.inside("./src/", "src\\cli\\a.roc")

expect ProjectPath.contains("docs/.ENV", ".env")

expect !ProjectPath.contains("docs/.envrc", ".env")

expect ProjectPath.check(" src\\cli\\View.roc ") == Ok("src/cli/View.roc")

expect ProjectPath.check("../secret.txt") == Err("Path not allowed: ../secret.txt. Use a path inside the project, like src/main.roc.")

expect ProjectPath.check("src\\..\\..\\x").is_err()

expect ProjectPath.check("/etc/passwd").is_err()

expect ProjectPath.check("~/x").is_err()

expect ProjectPath.check("C:/Windows/win.ini").is_err()

expect ProjectPath.check("") == Err("The path is empty. Give a file path like src/main.roc.")

expect ProjectPath.check_writable("src/a.roc") == Ok("src/a.roc")

expect ProjectPath.check_writable(".").is_err()

expect ProjectPath.check_writable("./").is_err()

expect ProjectPath.check_writable("./.").is_err()

expect ProjectPath.check_writable("../a.roc").is_err()

expect ProjectPath.check_writable(".git/config") == Err("Path not allowed: .git/config. Files inside .git are off-limits.")

expect ProjectPath.check_writable("./.GIT\\hooks\\pre-commit").is_err()

expect ProjectPath.check_writable("nido.conf") == Err("Path not allowed: nido.conf is nido's own configuration.")

expect ProjectPath.check_writable("./Nido.conf").is_err()

# Only the one in the project root is nido's.
expect ProjectPath.check_writable("docs/nido.conf") == Ok("docs/nido.conf")

expect ProjectPath.check_writable("sessions.db") == Err("Path not allowed: sessions.db is nido's session database.")

expect ProjectPath.check_writable("./Sessions.db-wal").is_err()

expect ProjectPath.check_writable("docs/sessions.db") == Ok("docs/sessions.db")

expect ProjectPath.check_writable(".gitignore") == Ok(".gitignore")

# The root `.env` is off-limits to reads and writes; a nested one is not the root file.
expect ProjectPath.check(".env") == Err("Path not allowed: .env is nido's own environment.")

expect ProjectPath.check("./.ENV") == Err("Path not allowed: .env is nido's own environment.")

expect ProjectPath.check_writable(".env") == Err("Path not allowed: .env is nido's own environment.")

expect ProjectPath.check("docs/.env") == Ok("docs/.env")
