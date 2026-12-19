import pf.Signal
import pf.Stderr
import pf.Stdin
import pf.Stdout
import ./Ansi
import ./ChatView
import ./Picker
import ./Start
import ./View
import ../agent/Session
import ../llm/Models

## The setup: the server URL (checked right away), statistics and thinking.
## Nothing is saved until every question is answered.
Setup :: [].{

	## On first start, then writes `nido.conf`. `Quit` is Ctrl+C or Ctrl+D.
	first! : Session.Ports, ChatView.Display => Try({ ports : Session.Ports, display : ChatView.Display }, [Quit])
	first! = |ports, display| {
		Stdout.line!(View.setup_title) ?? {}
		answered =
			match ask!(ports, display) {
				Ok(a) => a
				Err(Cancelled) => return Err(Quit)
			}
		save!(answered.ports, answered.settings)
		# The model picker follows below; picking clears the screen.
		Ok({ ports: answered.ports, display: display_of(answered.settings) })
	}

	## `/setup` in a session. On a new server the current model stays if it is
	## listed there; else the user picks one. Messages are printed here.
	change! : Session.Active, ChatView.Display => { active : Session.Active, display : ChatView.Display }
	change! = |active, display| {
		Stdout.line!("\n${View.setup_title}") ?? {}
		answered =
			match ask!(active.ports, display) {
				Ok(a) => a
				Err(Cancelled) => return canceled!(active, display)
			}
		next =
			if answered.settings.url == active.ports.client.base_url {
				active
			} else {
				match move!(answered, active.model) {
					Ok(moved) => moved
					Err(Cancelled) => return canceled!(active, display)
				}
			}
		save!(next.ports, answered.settings)
		{ active: next, display: display_of(answered.settings) }
	}

	## `/tools`: the permission of each tool in turn, then saved. They apply
	## even if saving fails. Messages are printed here.
	tools! : Session.Active, Session.Permissions => Try(Session.Permissions, [Cancelled])
	tools! = |active, current| {
		Stdout.line!("\n${View.tools_title}") ?? {}
		answered =
			match ask_permissions!(current) {
				Ok(p) => p
				Err(Cancelled) => {
					# Ctrl+C or Ctrl+D leave the cursor after the prompt.
					Stdout.write!("\n${View.block(View.tools_canceled)}") ?? {}
					return Err(Cancelled)
				}
			}
		match (active.ports.save_permissions!)(answered) {
			Ok({}) => Stdout.write!(View.block(View.tools_saved)) ?? {}
			Err(SaveFailed(msg)) => Stderr.write!(View.block(View.error(SaveFailed(msg)))) ?? {}
		}
		Ok(answered)
	}
}

ask_permissions! : Session.Permissions => Try(Session.Permissions, [Cancelled])
ask_permissions! = |current| {
	read_file = option!(View.permission_options("read_file"), current.read_file, View.tools_prompt)?
	list_dir = option!(View.permission_options("list_dir"), current.list_dir, View.tools_prompt)?
	write_file = option!(View.permission_options("write_file"), current.write_file, View.tools_prompt)?
	edit_file = option!(View.permission_options("edit_file"), current.edit_file, View.tools_prompt)?
	run_command = option!(View.permission_options("run_command"), current.run_command, View.tools_prompt)?
	Ok({ read_file, list_dir, write_file, edit_file, run_command })
}

## The questions. Ctrl+C while waiting for the server asks for the URL again.
ask! : Session.Ports, ChatView.Display => Try({ settings : Session.Settings, ports : Session.Ports, models : List(Models.Model) }, [Cancelled])
ask! = |ports, display| {
	var $default = ports.client.base_url
	while True {
		Stdout.line!(View.url_question($default)) ?? {}
		input = read!(View.setup_prompt)?
		url = if (input.trim().is_empty()) $default else Session.server_url(input)
		checked = { ..ports, client: (ports.client_for)(url) }
		# A blank line, then the status line, which `connected` replaces.
		Stdout.write!("\n${View.checking(url)}") ?? {}
		match Session.connect!(checked, |e| Stdout.write!(View.setup_wait_event(e)) ?? {}) {
			Ok(models) => {
				Stdout.line!(View.connected(url, models.len())) ?? {}
				statistics = option!(View.statistics_options, display.statistics, View.setup_prompt)?
				thinking = option!(View.thinking_options, display.thinking, View.setup_prompt)?
				return Ok({ settings: { url, statistics, thinking }, ports: checked, models })
			}
			Err(Interrupted) => {
				Stdout.line!("") ?? {}
				$default = url
			}
			Err(err) => {
				Stdout.write!(Ansi.clear_line) ?? {}
				Stderr.line!(View.error(err)) ?? {}
				$default = url
			}
		}
	}
}

## One of `View`'s option lists at `prompt`; Enter keeps `current`.
option! = |{ question, items }, current, prompt| {
	current_label = items.keep_if(|(_, _, value)| value == current).map(|(label, _, _)| label).first() ?? ""
	Stdout.line!(View.options(question, items.map(|(label, note, _)| (label, note)), current_label)) ?? {}
	while True {
		input = read!(prompt)?
		match Session.choice(items, input) {
			Chosen((_, _, value)) => return Ok(value)
			Empty => return Ok(current)
			Invalid => Stdout.line!(View.not_listed) ?? {}
		}
	}
}

## One line after `prompt`. Ctrl+C or Ctrl+D cancel.
read! : Str => Try(Str, [Cancelled])
read! = |prompt| {
	Stdout.write!(prompt) ?? {}
	match Stdin.line!() {
		Ok(line) => Ok(line)
		Err(Interrupted) => {
			_ = Signal.poll!()
			Err(Cancelled)
		}
		Err(_) => Err(Cancelled)
	}
}

## The model to use on the new server: the current one if listed, else a pick.
move! = |answered, current| {
	model =
		match Session.start(answered.models, Ok(current.id)) {
			Ok(m) => m
			Err(Pick) =>
				match Picker.pick!(answered.ports, Err(None)) {
					Ok(m) => m
					Err(_) => return Err(Cancelled)
				}
		}
	# A blank line; the loading line and the result go below it.
	Stdout.write!("\n") ?? {}
	match Session.select!(answered.ports, model, Start.on_wait!) {
		Ok(moved) => {
			text = if (model.id == current.id) View.moved(model.name, answered.settings.url) else View.switched(model.name)
			Stdout.line!(text) ?? {}
			Ok(moved)
		}
		Err(Interrupted) => Err(Cancelled)
		Err(err) => {
			Stdout.write!(Ansi.clear_line) ?? {}
			Stderr.line!(View.error(err)) ?? {}
			Err(Cancelled)
		}
	}
}

## A failure is printed; the settings still apply until nido quits.
save! : Session.Ports, Session.Settings => {}
save! = |ports, settings|
	match (ports.save_settings!)(settings) {
		Ok({}) => Stdout.write!(View.block(View.settings_saved)) ?? {}
		Err(SaveFailed(msg)) => Stderr.write!(View.block(View.error(SaveFailed(msg)))) ?? {}
	}

## Ctrl+C leaves the cursor after a prompt or a status line.
canceled! = |active, display| {
	Stdout.write!("\n${View.block(View.setup_canceled)}") ?? {}
	{ active, display }
}

display_of : Session.Settings -> ChatView.Display
display_of = |settings| { statistics: settings.statistics, thinking: settings.thinking }
