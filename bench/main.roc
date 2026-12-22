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
import ./Check
import ./Models
import ./Runner
import ./Tasks

## The benchmark app: run the Roc tasks against a real model through nido.

Outcome : {
	name : Str,
	passed : Bool,
	duration_ms : U64,
	prompt_tokens : Try(U64, [Unknown]),
	generated_tokens : Try(U64, [Unknown]),
	errors : List(Str),
	answer : Str,
	transcript : Str,
	tools : List(Str),
}

## Run the benchmark suite described by the command line.
main! = |argv| {
	arg_strs = argv.map(|arg| OsStr.to_str_try(arg) ?? "")
	options =
		match Args.parse(arg_strs) {
			Ok(parsed) => parsed
			Err(BadArg(arg)) => {
				Stderr.line!("Unknown or invalid argument: ${arg}") ?? {}
				return Err(Exit(2))
			}
		}

	if options.list {
		for task in Tasks.all {
			Stdout.line!("${pad_right(task.name, 12)} ${task.description}") ?? {}
		}
		return Ok({})
	}

	windows =
		match System.target!().os() {
			Windows(_) => True
			_ => False
		}
	binary =
		if !options.binary.is_empty() {
			options.binary
		} else {
			cwd = match Env.cwd!() {
				Ok(path) => Path.display(path)
				Err(_) => "."
			}
			exe = if windows {
				"dist\\nido.exe"
			} else {
				"dist/nido"
			}
			"${cwd}${
				if windows {
					"\\"
				} else {
					"/"
				}
			}${exe}"
		}
	if !(Path.is_file!(Path.utf8(binary)) ?? False) {
		Stderr.line!("nido binary not found: ${binary}. Run `task build` first.") ?? {}
		return Err(Exit(2))
	}

	model =
		if !options.model.is_empty() {
			Ok(options.model)
		} else {
			Models.loaded!(options.url)
		}
	model_id =
		match model {
			Ok(id) => id
			Err(Failed(message)) => {
				Stderr.line!(message) ?? {}
				return Err(Exit(2))
			}
		}

	if !options.only.is_empty() {
		unknown =
			options.only.keep_if(
				|name| Tasks.all.keep_if(|task| task.name == name).is_empty(),
			)
		if !unknown.is_empty() {
			Stderr.line!("Unknown task(s): ${Str.join_with(unknown, ", ")}") ?? {}
			return Err(Exit(2))
		}
	}
	selected =
		if options.only.is_empty() {
			Tasks.all
		} else {
			Tasks.all.keep_if(|task| options.only.contains(task.name))
		}

	root =
		match Env.create_temp_dir_with_prefix!("nido-bench-") {
			Ok(path) => path
			Err(TempDirErr(err)) => {
				Stderr.line!("Could not create a temporary directory: ${err.to_str()}") ?? {}
				return Err(Exit(1))
			}
		}
	Stdout.line!(
		"nido benchmark (Roc) · model ${model_id} · ${selected.len().to_str()} task(s) · workspace ${Path.display(root)}",
	) ?? {}

	config = {
		binary,
		url: options.url,
		model: model_id,
		timeout_ms: options.timeout_s * 1000,
		startup_ms: options.startup_s * 1000,
		approval: options.approval,
	}

	suite_started = Monotonic.now!()
	var $results = []
	var $passed = 0.U64
	var $total_prompt = 0.U64
	var $total_generated = 0.U64
	var $index = 0.U64
	for task in selected {
		$index = $index + 1
		prefix = "[${$index.to_str()}/${selected.len().to_str()}] ${task.name}"
		Stdout.write!("${prefix}  …") ?? {}
		workdir = Path.join(root, "${$index.to_str()}-${task.name}")
		result =
			match Runner.run_task!(config, task, workdir) {
				Ok(run) => {
					errors = Check.errors(task, run)
					{
						name: task.name,
						passed: errors.is_empty(),
						duration_ms: run.duration_ms,
						prompt_tokens: run.prompt_tokens,
						generated_tokens: run.generated_tokens,
						errors,
						answer: run.answer,
						transcript: run.transcript,
						tools: run.actions.map(|action| action.tool),
					}
				}
				Err(Failed(message)) => {
					{
						name: task.name,
						passed: False,
						duration_ms: 0,
						prompt_tokens: Err(Unknown),
						generated_tokens: Err(Unknown),
						errors: [message],
						answer: "",
						transcript: "",
						tools: [],
					}
				}
			}

		status = if result.passed {
			"PASS"
		} else {
			"FAIL"
		}
		tools_text = if result.tools.is_empty() {
			"none"
		} else {
			Str.join_with(result.tools, ",")
		}
		Stdout.write!(
			"\r${prefix}  ${status}  ${duration_text(result.duration_ms)}  tools: ${tools_text}  ${format_tokens(result.prompt_tokens)} in/${format_tokens(result.generated_tokens)} out\n",
		) ?? {}
		for error in result.errors {
			Stdout.line!("      - ${error}") ?? {}
		}
		answer_line = preview_text(Str.replace_each(result.answer, "\n", " "), 100)
		if !answer_line.is_empty() {
			Stdout.line!("      answer: ${answer_line}") ?? {}
		}
		if options.verbose {
			Stdout.line!("      --- transcript ---") ?? {}
			for line in Str.split_on(result.transcript, "\n") {
				Stdout.line!("      | ${line}") ?? {}
			}
			Stdout.line!("      --- end ---") ?? {}
		}

		$results = $results.append(result)
		if result.passed {
			$passed = $passed + 1
		}
		$total_prompt = $total_prompt + count_or_zero(result.prompt_tokens)
		$total_generated = $total_generated + count_or_zero(result.generated_tokens)
		if !options.keep {
			Path.delete_all!(workdir) ?? {}
		}
	}

	if options.keep {
		Stdout.line!("kept workspaces in ${Path.display(root)}") ?? {}
	} else {
		Path.delete_all!(root) ?? {}
	}
	elapsed_ms = Monotonic.elapsed!(suite_started).to_millis()
	Stdout.line!(
		"\nsummary: ${$passed.to_str()}/${$results.len().to_str()} passed · ${duration_text(elapsed_ms)} · ${format_plain($total_prompt)} in / ${format_plain($total_generated)} out",
	) ?? {}
	for result in $results {
		mark = if result.passed {
			"PASS"
		} else {
			"FAIL"
		}
		Stdout.line!(
			"  ${mark}  ${pad_right(result.name, 12)} ${duration_text(result.duration_ms)}  ${format_tokens(result.generated_tokens)} out",
		) ?? {}
	}

	if $passed == $results.len() {
		Ok({})
	} else {
		Err(Exit(1))
	}
}

## `61.2s` with one decimal.
duration_text : U64 -> Str
duration_text = |ms| {
	seconds = ms // 1000
	tenth = (ms % 1000) // 100
	"${seconds.to_str()}.${tenth.to_str()}s"
}

format_tokens : Try(U64, [Unknown]) -> Str
format_tokens = |count|
	match count {
		Ok(n) => format_plain(n)
		Err(Unknown) => "?"
	}

format_plain : U64 -> Str
format_plain = |n|
	if n < 1000 {
		n.to_str()
	} else {
		hundreds = (n + 50) // 100
		"${(hundreds // 10).to_str()}.${(hundreds % 10).to_str()}k"
	}

count_or_zero : Try(U64, [Unknown]) -> U64
count_or_zero = |count|
	match count {
		Ok(n) => n
		Err(Unknown) => 0
	}

pad_right : Str, U64 -> Str
pad_right = |text, width| {
	size = text.count_utf8_bytes()
	"${text}${Str.repeat(" ", if (width > size) width - size else 0)}"
}

preview_text : Str, U64 -> Str
preview_text = |text, max|
	if text.count_utf8_bytes() <= max {
		text
	} else {
		head = Str.from_utf8_lossy(text.to_utf8().take_first(max)).drop_suffix("\u(fffd)")
		"${head}…"
	}
