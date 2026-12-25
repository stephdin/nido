import pf.Stderr
import pf.Stdout
import ./Ansi
import ./Input
import ./Picker
import ./Read
import ./Start
import ./View
import ../agent/Server
import ../agent/Session
import ../agent/Tools
import ../config/Config
import ../llm/Models

## The setup: the server URL (checked right away), statistics and thinking.
## Nothing is saved until every question is answered.
Setup :: [].{

	## The ports for the server set up, and how answers show.
	Ready : { ports : Session.Ports, display : Config.Display }

	## What to use after `/setup`.
	Changed : { active : Session.Active, display : Config.Display }

	## On first start, then writes `nido.conf`. `Quit` is Ctrl+C or Ctrl+D.
	first! : Session.Ports, Config.Save, Config.Display => Try(Ready, [Quit])
	first! = |ports, save, display| {
		Stdout.line!(View.setup_title) ?? {}
		answered =
			match ask!(ports, display) {
				Ok(a) => a
				Err(Cancelled) => return Err(Quit)
			}
		save!(save, answered.settings)
		# The model picker follows below; picking clears the screen.
		Ok({ ports: answered.ports, display: answered.settings.display })
	}

	## `/setup` in a session. On a new server the current model stays if it is
	## listed there; else the user picks one. Messages are printed here.
	change! : Session.Active, Config.Save, Config.Display => Changed
	change! = |active, save, display| {
		Stdout.line!("\n${View.setup_title}") ?? {}
		answered =
			match ask!(active.ports, display) {
				Ok(a) => a
				Err(Cancelled) => return canceled!(active, display)
			}
		next =
			if answered.settings.url == active.ports.endpoint.url {
				active
			} else {
				match move!(answered, save, active.model) {
					Ok(moved) => moved
					Err(Cancelled) => return canceled!(active, display)
				}
			}
		save!(save, answered.settings)
		{ active: next, display: answered.settings.display }
	}

	## `/tools`: the permission of each tool in turn, then saved. They apply
	## even if saving fails. Messages are printed here.
	tools! : Config.Save, Session.Permissions => Try(Session.Permissions, [Cancelled])
	tools! = |save, current| {
		Stdout.line!("\n${View.tools_title}") ?? {}
		answered =
			match ask_permissions!(current) {
				Ok(p) => p
				Err(Cancelled) => {
					# Ctrl+C or Ctrl+D leave the cursor after the prompt.
					Stdout.write!("\n${View.block(View.tools_unchanged)}") ?? {}
					return Err(Cancelled)
				}
			}
		match (save.permissions!)(answered) {
			Ok({}) => Stdout.write!(View.block(View.tools_saved)) ?? {}
			Err(SaveFailed(msg)) => Stderr.write!(View.block(View.error(SaveFailed(msg)))) ?? {}
		}
		Ok(answered)
	}
}

ask_permissions! : Session.Permissions => Try(Session.Permissions, [Cancelled])
ask_permissions! = |current| {
	var $answered = []
	for tool in Tools.all {
		now = Tools.permission(current, tool.name)
		permission = option!(View.permission_options(tool), now, View.tools_prompt)?
		$answered = $answered.append({ tool: tool.name, permission })
	}
	Ok($answered)
}

## The answers, the ports for the new URL and that server's models.
Answered : {
	settings : Config.Setup,
	ports : Session.Ports,
	models : List(Models.Model),
}

## The questions. Ctrl+C while waiting for the server asks for the URL again.
ask! : Session.Ports, Config.Display => Try(Answered, [Cancelled])
ask! = |ports, display| {
	var $default = ports.endpoint.url
	while True {
		Stdout.line!(View.url_question($default)) ?? {}
		input = read!(View.setup_prompt)?
		url = if (input.trim().is_empty()) $default else Input.server_url(input)
		checked = { ..ports, endpoint: { ..ports.endpoint, url, client: (ports.client_for)(url) } }
		# A blank line, then the status line, which `connected` replaces.
		Stdout.write!("\n${View.checking(url)}") ?? {}
		match Server.connect!(checked, |e| Stdout.write!(View.setup_wait_event(e)) ?? {}) {
			Ok(models) => {
				Stdout.line!(View.connected(url, models.len())) ?? {}
				answers = ask_display!(display)?
				return Ok({ settings: { url, display: answers }, ports: checked, models })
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

## The display questions; Enter keeps what `display` has.
ask_display! : Config.Display => Try(Config.Display, [Cancelled])
ask_display! = |display| {
	statistics = option!(View.statistics_options, display.statistics, View.setup_prompt)?
	thinking = option!(View.thinking_options, display.thinking, View.setup_prompt)?
	Ok({ statistics, thinking })
}

## One of `View`'s questions at `prompt`; Enter keeps `current`.
option! = |{ question, items }, current, prompt| {
	labels = items.map(|(label, note, _)| (label, note))
	chosen = items.keep_if(|(_, _, value)| value == current).map(|(label, _, _)| label)
	Stdout.line!(View.options(question, labels, chosen.first() ?? "")) ?? {}
	while True {
		input = read!(prompt)?
		match Input.choice(items, input) {
			Chosen((_, _, value)) => return Ok(value)
			Empty => return Ok(current)
			Invalid => Stdout.line!(View.not_listed) ?? {}
		}
	}
}

## One line after `prompt`. Ctrl+C, Ctrl+D or a garbled line cancel.
read! : Str => Try(Str, [Cancelled])
read! = |prompt|
	match Read.line!(prompt) {
		Typed(line) => Ok(line)
		_ => Err(Cancelled)
	}

## The model to use on the new server: the current one if listed, else a pick.
move! = |answered, save, current| {
	model =
		match Server.start(answered.models, Ok(current.id)) {
			Ok(m) => m
			Err(Pick) =>
				match Picker.pick!(answered.ports, Err(None)) {
					Ok(m) => m
					Err(_) => return Err(Cancelled)
				}
		}
	# A blank line; the loading line and the result go below it.
	Stdout.write!("\n") ?? {}
	match Server.select!(answered.ports, model, Start.on_wait!) {
		Ok(moved) => {
			(save.model!)(moved.model.id) ?? {}
			text =
				if model.id == current.id {
					View.moved(model.name, answered.settings.url)
				} else {
					View.switched(model.name)
				}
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
save! : Config.Save, Config.Setup => {}
save! = |save, settings|
	match (save.settings!)(settings) {
		Ok({}) => Stdout.write!(View.block(View.settings_saved)) ?? {}
		Err(SaveFailed(msg)) => Stderr.write!(View.block(View.error(SaveFailed(msg)))) ?? {}
	}

## Ctrl+C leaves the cursor after a prompt or a status line.
canceled! = |active, display| {
	Stdout.write!("\n${View.block(View.settings_unchanged)}") ?? {}
	{ active, display }
}
