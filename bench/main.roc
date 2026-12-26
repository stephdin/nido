app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Env
import pf.Monotonic
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdout
import pf.System
import ./Args
import ./Models
import ./Report
import ./Runner
import ./Tasks

## The benchmark app: run the Roc tasks against a real model through nido.
main! = |argv|
	match Args.parse(argv.map(|arg| OsStr.to_str_try(arg) ?? "")) {
		Err(BadArg(arg)) => stop!(2, "Unknown or invalid argument: ${arg}")
		Ok(options) if options.list => {
			print!(Report.list)
			Ok({})
		}
		Ok(options) => bench!(options)
	}

## Find the binary, the model and the tasks, then run them in a temporary folder.
bench! = |options| {
	binary = if (options.binary.is_empty()) default_binary!() else options.binary
	if !(Path.is_file!(Path.utf8(binary)) ?? False) {
		return stop!(2, "nido binary not found: ${binary}. Run `task build` first.")
	}
	found = if (options.model.is_empty()) Models.loaded!(options.url) else Ok(options.model)
	model =
		match found {
			Ok(id) => id
			Err(Failed(message)) => return stop!(2, message)
		}
	unknown = options.only.keep_if(|name| !Tasks.all.any(|task| task.name == name))
	if !unknown.is_empty() {
		return stop!(2, "Unknown task(s): ${Str.join_with(unknown, ", ")}")
	}
	tasks =
		Tasks.all.keep_if(|task| options.only.is_empty() or options.only.contains(task.name))
	root =
		match Env.create_temp_dir_with_prefix!("nido-bench-") {
			Ok(path) => path
			Err(TempDirErr(err)) =>
				return stop!(1, "Could not create a temporary directory: ${err.to_str()}")
		}
	count = "${tasks.len().to_str()} task(s)"
	print!(["nido benchmark (Roc) · model ${model} · ${count} · workspace ${Path.display(root)}"])

	started = Monotonic.now!()
	config = {
		binary,
		url: options.url,
		model,
		timeout_ms: options.timeout_s * 1000,
		startup_ms: options.startup_s * 1000,
		approval: options.approval,
	}
	results = run_tasks!(config, tasks, root, options)
	if options.keep {
		print!(["kept workspaces in ${Path.display(root)}"])
	} else {
		Path.delete_all!(root) ?? {}
	}
	print!(Report.summary(results, Monotonic.elapsed!(started).to_millis()))
	if (results.all(Report.passed)) Ok({}) else Err(Exit(1))
}

## Each task in its own folder under `root`, reported as it finishes.
run_tasks! : Runner.Config, List(Tasks.Task), Path, Args.Options => List(Report.Outcome)
run_tasks! = |config, tasks, root, options| {
	var $results = []
	for task in tasks {
		number = ($results.len() + 1).to_str()
		prefix = "[${number}/${tasks.len().to_str()}] ${task.name}"
		Stdout.write!("${prefix}  …") ?? {}
		folder = Path.join(root, "${number}-${task.name}")
		result = Report.outcome_of(task, Runner.run_task!(config, task, folder))
		# The report's first line replaces the one that says it is running.
		Stdout.write!("\r") ?? {}
		print!(Report.result(prefix, result, options.verbose))
		if !options.keep {
			Path.delete_all!(folder) ?? {}
		}
		$results = $results.append(result)
	}
	$results
}

## `dist/nido` under the current folder.
default_binary! : () => Str
default_binary! = || {
	folder =
		match Env.cwd!() {
			Ok(path) => Path.display(path)
			Err(_) => "."
		}
	match System.target!().os() {
		Windows(_) => "${folder}\\dist\\nido.exe"
		_ => "${folder}/dist/nido"
	}
}

print! : List(Str) => {}
print! = |lines|
	for line in lines {
		Stdout.line!(line) ?? {}
	}

stop! = |code, message| {
	Stderr.line!(message) ?? {}
	Err(Exit(code))
}
