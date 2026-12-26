import pf.Path
import pf.System
import ../agent/Tools

## `Tools.Files`: file access relative to the working directory.
Files :: [].{
	port : Tools.Files
	port = { read_file!, list_dir!, write_file!, walk!, delete!, move! }
}

## Basic-cli's UTF-8 paths split at `/`; the model may write `\` on Windows.
path_of = |path| Path.utf8(Str.replace_each(path, "\\", "/"))

## Whether `path` is `root` or under it, after normalizing Windows paths.
within : Str, Str, Bool -> Bool
within = |root, path, windows| {
	base = normalized(root, windows)
	target = normalized(path, windows)
	prefix = if (base.ends_with("/")) base else "${base}/"
	target == base or target.starts_with(prefix)
}

normalized = |text, windows| {
	slashed = if (windows) Str.replace_each(text, "\\", "/") else text
	trimmed = if (slashed == "/") slashed else slashed.drop_suffix("/")
	if (windows) trimmed.with_ascii_lowercased() else trimmed
}

## Refuse a path whose existing target or ancestor resolves outside the project.
inside! = |path| {
	root =
		match Path.canonicalize!(Path.utf8(".")) {
			Ok(resolved) => resolved
			Err(PathErr(err, _)) =>
				return Err(Other("Could not resolve the project folder: ${err.to_str()}"))
		}
	existing = nearest_existing!(path)?
	resolved =
		match Path.canonicalize!(existing) {
			Ok(target) => target
			Err(PathErr(err, _)) => return Err(Other(err.to_str()))
		}
	windows =
		match System.target!().os() {
			Windows(_) => True
			_ => False
		}
	if within(Path.display(root), Path.display(resolved), windows) {
		Ok({})
	} else {
		Err(Other("Path not allowed: it points outside the project"))
	}
}

## `path` if it exists, else its nearest existing ancestor, or `.`.
nearest_existing! = |path| {
	var $current = path
	while True {
		match Path.exists!($current) {
			Ok(True) => return Ok($current)
			Ok(False) =>
				match Path.parent($current) {
					Ok(parent) => {
						$current = if (Path.display(parent).is_empty()) Path.utf8(".") else parent
					}
					Err(NoParent) => {
						return Err(Other("Path not allowed: it points outside the project"))
					}
				}
			Err(PathErr(err, _)) => return Err(Other(err.to_str()))
		}
	}
}

## Files paths with `/`, without empty or `.` segments.
relative_of : Str -> Str
relative_of = |path| {
	segments =
		Str.split_on(Str.replace_each(path, "\\", "/"), "/")
			.keep_if(|segment| segment != "" and segment != ".")
	Str.join_with(segments, "/")
}

## Whether an entry is the `.git` folder or link (any case).
is_git : Str -> Bool
is_git = |name| name.with_ascii_lowercased() == ".git"

## Whether an entry is a `.env` file (any case); walks skip it.
is_env : Str -> Bool
is_env = |name| name.with_ascii_lowercased() == ".env"

## Whether `path` is the project root's `.env`, which tools may not read or change.
is_root_env : Str -> Bool
is_root_env = |path| relative_of(path).with_ascii_lowercased() == ".env"

env_blocked : Str
env_blocked = "Path not allowed: .env is nido's own environment."

## Whether a symlink entry resolves to a file inside the project.
link_file! : Path => Bool
link_file! = |entry|
	match inside!(entry) {
		Err(_) => False
		Ok({}) =>
			match Path.canonicalize!(entry) {
				Err(_) => False
				Ok(target) =>
					match Path.type!(target) {
						Ok(IsFile) => True
						_ => False
					}
			}
	}

## Every file under `dir` with `/` paths relative to the project root.
## Unreadable folders are skipped; directory symlinks are skipped to avoid cycles.
walk_dir! : Path, Str => Try(List(Str), [Other(Str)])
walk_dir! = |dir, rel| {
	entries =
		match Path.list!(dir) {
			Ok(paths) => paths
			Err(PathErr(err, _)) => return Err(Other(err.to_str()))
		}
	var $files = []
	for entry in entries {
		name = Path.display(Path.filename(entry) ?? entry)
		if !is_git(name) and !is_env(name) {
			child = if rel.is_empty() {
				name
			} else {
				"${rel}/${name}"
			}
			match Path.type!(entry) {
				Ok(IsFile) => {
					$files = $files.append(child)
				}
				Ok(IsDir) => {
					match walk_dir!(entry, child) {
						Ok(children) => {
							$files = $files.concat(children)
						}
						Err(_) => {}
					}
				}
				Ok(IsSymLink) => {
					if link_file!(entry) {
						$files = $files.append(child)
					}
				}
				_ => {}
			}
		}
	}
	Ok($files)
}

## Every file under a project path, or why the walk failed.
walk! : Str => Tools.Walk
walk! = |path| {
	rel = relative_of(path)
	requested = if (rel.is_empty()) Path.utf8(".") else Path.utf8(rel)
	match inside!(requested) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	resolved =
		match Path.canonicalize!(requested) {
			Ok(target) => target
			Err(PathErr(err, _)) =>
				return Err(
					if err == NotFound {
						NotFound
					} else {
						Other(err.to_str())
					},
				)
		}
	match Path.type!(resolved) {
		Ok(IsFile) => Ok([rel])
		Ok(IsDir) => walk_dir!(resolved, rel)
		Ok(_) => Ok([])
		Err(PathErr(err, _)) =>
			Err(
				if err == NotFound {
					NotFound
				} else {
					Other(err.to_str())
				},
			)
	}
}

read_file! : Str => Try(Str, [NotFound, IsADirectory, Other(Str)])
read_file! = |path| {
	if is_root_env(path) {
		return Err(Other(env_blocked))
	}
	file = path_of(path)
	match inside!(file) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	match Path.read_utf8!(file) {
		Ok(text) => Ok(text)
		Err(PathErr(err, _)) =>
			if err == NotFound {
				Err(NotFound)
			} else if err == IsADirectory {
				Err(IsADirectory)
			} else {
				Err(Other(err.to_str()))
			}
	}
}

## Creates missing folders first.
write_file! : Str, Str => Try({}, [Other(Str)])
write_file! = |path, text| {
	if is_root_env(path) {
		return Err(Other(env_blocked))
	}
	file = path_of(path)
	match inside!(file) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	match Path.parent(file) {
		Ok(dir) if !Path.display(dir).is_empty() => {
			match Path.create_all!(dir) {
				Ok({}) => {}
				Err(PathErr(err, _)) => return Err(Other(err.to_str()))
			}
		}
		_ => {}
	}
	match Path.write_utf8!(file, text) {
		Ok({}) => Ok({})
		Err(PathErr(err, _)) => Err(Other(err.to_str()))
	}
}

## Entry names only, without the folder.
list_dir! : Str => Try(List({ name : Str, is_dir : Bool }), [NotFound, NotADirectory, Other(Str)])
list_dir! = |path| {
	dir = path_of(path)
	match inside!(dir) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	match Path.type!(dir) {
		Ok(IsDir) => {}
		Ok(_) => return Err(NotADirectory)
		Err(PathErr(err, _)) => return Err(if (err == NotFound) NotFound else Other(err.to_str()))
	}

	match Path.list!(dir) {
		Ok(paths) => {
			var $entries = []
			for entry in paths {
				name = Path.display(Path.filename(entry) ?? entry)
				is_dir = Path.is_dir!(entry) ?? False
				$entries = $entries.append({ name, is_dir })
			}
			Ok($entries)
		}
		Err(PathErr(err, _)) => Err(Other(err.to_str()))
	}
}

## Delete a file, symlink, or folder and everything under it.
delete! : Str => Try({}, [NotFound, Other(Str)])
delete! = |path| {
	if is_root_env(path) {
		return Err(Other(env_blocked))
	}
	if relative_of(path).is_empty() {
		return Err(Other("Path not allowed: the project root"))
	}
	file = path_of(path)
	match inside!(file) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	match Path.type!(file) {
		Err(PathErr(err, _)) => Err(if (err == NotFound) NotFound else Other(err.to_str()))
		Ok(IsDir) =>
			match Path.delete_all!(file) {
				Ok({}) => Ok({})
				Err(PathErr(err, _)) => Err(if (err == NotFound) NotFound else Other(err.to_str()))
			}
		Ok(_) =>
			match Path.delete!(file) {
				Ok({}) => Ok({})
				Err(PathErr(err, _)) => Err(if (err == NotFound) NotFound else Other(err.to_str()))
			}
	}
}

## Move or rename a file or folder, creating missing destination folders.
move! : Str, Str => Try({}, [NotFound, Exists, Other(Str)])
move! = |from, to| {
	if is_root_env(from) or is_root_env(to) {
		return Err(Other(env_blocked))
	}
	if relative_of(from).is_empty() or relative_of(to).is_empty() {
		return Err(Other("Path not allowed: the project root"))
	}
	source = path_of(from)
	target = path_of(to)
	match inside!(source) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	match inside!(target) {
		Ok({}) => {}
		Err(Other(message)) => return Err(Other(message))
	}
	match Path.exists!(source) {
		Ok(True) => {}
		Ok(False) => return Err(NotFound)
		Err(PathErr(err, _)) => return Err(Other(err.to_str()))
	}
	match Path.exists!(target) {
		Ok(True) => return Err(Exists)
		Ok(False) => {}
		Err(PathErr(err, _)) => return Err(Other(err.to_str()))
	}
	match Path.parent(target) {
		Ok(dir) if !Path.display(dir).is_empty() => {
			match Path.create_all!(dir) {
				Ok({}) => {}
				Err(PathErr(err, _)) => return Err(Other(err.to_str()))
			}
		}
		_ => {}
	}
	match Path.rename!(source, target) {
		Ok({}) => Ok({})
		Err(PathErr(err, _)) =>
			if err == NotFound {
				Err(NotFound)
			} else {
				Err(Other(err.to_str()))
			}
	}
}

# Tests

expect within("/project", "/project", False)

expect within("/project", "/project/src/main.roc", False)

expect !within("/project", "/project2/main.roc", False)

expect !within("/project", "/secret", False)

expect within("C:\\project", "C:/Project/src", True)

expect within("/", "/etc/passwd", False)

expect !within("/p", "/p\\../secret", False)

expect relative_of("src\\cli") == "src/cli"

expect relative_of("./src/") == "src"

expect relative_of(".") == ""

expect is_git(".GIT")

expect !is_git(".gitignore")

expect is_env(".ENV")

expect !is_env(".envrc")

expect is_root_env("./.env")

expect !is_root_env("docs/.env")
