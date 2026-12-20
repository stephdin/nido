import pf.Path
import ../agent/Tools

## `Tools.Files`: file access relative to the working directory.
Files :: [].{
	port : Tools.Files
	port = { read_file!, list_dir!, write_file! }
}

read_file! : Str => Try(Str, [NotFound, IsADirectory, Other(Str)])
read_file! = |path| {
	match Path.read_utf8!(Path.utf8(path)) {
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
	# `Path.parent` only splits at `/`.
	file = Path.utf8(Str.replace_each(path, "\\", "/"))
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
	dir = Path.utf8(path)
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
