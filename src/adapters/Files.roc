import pf.Path

## The real `Tools.Files` port: file access relative to the working directory.
Files :: [].{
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

	## The entries of a directory, with their names only (no folder).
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
}
