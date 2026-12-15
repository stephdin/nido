## The `{"path": ...}` argument of the file tools, and which paths are allowed.
PathArg :: [].{

	## A missing path decodes as "".
	Args := { path : Str ?? "" }.{
		is_eq : _
		parser_for : _
	}

	## The path in a tool call's arguments.
	decode : Str -> Try(Str, [InvalidJson(Str)])
	decode = |arguments| {
		args : Args
		args = Json.parse(arguments)?
		Ok(args.path)
	}

	## Only paths inside the project: no absolute paths, drive letters, `~` or `..`.
	## `Err` holds the message for the model.
	check : Str -> Try(Str, Str)
	check = |path| {
		trimmed = path.trim()
		if trimmed.is_empty() {
			return Err("The path is empty. Give a file path like src/main.roc.")
		}

		segments = Str.split_on(Str.replace_each(trimmed, "\\", "/"), "/")
		absolute = trimmed.starts_with("/") or trimmed.starts_with("\\") or trimmed.starts_with("~") or trimmed.contains(":")
		if absolute or segments.contains("..") {
			return Err("Path not allowed: ${trimmed}. Use a path inside the project, like src/main.roc.")
		}

		Ok(trimmed)
	}
}

# Tests

expect PathArg.decode("{\"path\":\"src\"}") == Ok("src")

expect PathArg.decode("{\"file\":\"a.roc\"}") == Ok("")

expect PathArg.decode("not json").is_err()

expect PathArg.check(" src\\cli\\View.roc ") == Ok("src\\cli\\View.roc")

expect PathArg.check("../secret.txt") == Err("Path not allowed: ../secret.txt. Use a path inside the project, like src/main.roc.")

expect PathArg.check("src\\..\\..\\x").is_err()

expect PathArg.check("/etc/passwd").is_err()

expect PathArg.check("~/x").is_err()

expect PathArg.check("C:/Windows/win.ini").is_err()

expect PathArg.check("") == Err("The path is empty. Give a file path like src/main.roc.")
