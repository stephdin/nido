app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Path
import pf.Stdout
import ./Lint

## Check nido's Roc files against the house rules: `task lint`.
main! = |_args| {
	files = roc_files!("src")?.concat(roc_files!("lint")?)
	var $problems = []
	for path in files {
		text = Path.read_utf8!(Path.utf8(path))?
		$problems = $problems.concat(Lint.check(path, text))
	}
	for problem in $problems {
		Stdout.line!(Lint.format(problem))?
	}
	Stdout.line!(Lint.summary($problems.len(), files.len()))?
	if ($problems.is_empty()) Ok({}) else Err(Exit(1))
}

## Every `.roc` file under `dir`, as a path with `/`.
roc_files! = |dir| {
	var $found = []
	for entry in Path.list!(Path.utf8(dir))? {
		path = Str.replace_each(Path.display(entry), "\\", "/")
		if Path.is_dir!(entry) ?? False {
			$found = $found.concat(roc_files!(path)?)
		} else if path.ends_with(".roc") {
			$found = $found.append(path)
		}
	}
	Ok($found)
}
