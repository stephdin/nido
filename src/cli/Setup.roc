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
import ../config/Env
import ../llm/Models
import ../llm/Provider

## The setup: the provider, its URL (checked right away), a required key and
## the display. Nothing is saved until every question is answered.
Setup :: [].{

	## Where setup's answers are saved: `nido.conf` and `.env`.
	Save : {
		config : Config.Save,
		env : Env.Save,
	}

	## The ports for the provider set up, how answers show, and the loaded env.
	Ready : {
		ports : Session.Ports,
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## What to use after `/setup`.
	Changed : {
		active : Session.Active,
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## On first start, then writes `nido.conf` and `.env`. `Quit` is Ctrl+C or Ctrl+D.
	first! : Session.Ports, Save, Env.Map, Config.KeyEnv, Config.Display => Try(Ready, [Quit])
	first! = |ports, writes, env, api_key_env, display| {
		Stdout.line!(View.setup_title) ?? {}
		answered =
			match ask!(ports, api_key_env, display, env) {
				Ok(a) => a
				Err(Cancelled) => return Err(Quit)
			}
		saved_env = save_key!(writes.env, answered.pending_key, answered.env)
		save!(writes.config, answered.settings)
		# The model picker follows below; picking clears the screen.
		Ok({
			ports: answered.ports,
			display: answered.settings.display,
			env: saved_env,
			api_key_env: answered.api_key_env,
		})
	}

	## `/setup` in a session. On a new provider or server the current model stays
	## if it is listed there; else the user picks one. Messages are printed here.
	change! : Session.Active, Save, Env.Map, Config.KeyEnv, Config.Display => Changed
	change! = |active, writes, env, api_key_env, display| {
		Stdout.line!("\n${View.setup_title}") ?? {}
		answered =
			match ask!(active.ports, api_key_env, display, env) {
				Ok(a) => a
				Err(Cancelled) => return canceled!(active, display, env, api_key_env)
			}
		provider_changed = answered.settings.provider.name != active.ports.endpoint.provider.name
		url_changed = answered.settings.url != active.ports.endpoint.url
		next =
			if !provider_changed and !url_changed {
				active
			} else {
				match move!(answered, writes.config, active, provider_changed) {
					Ok(moved) => moved
					Err(Cancelled) => return canceled!(active, display, env, api_key_env)
				}
			}
		saved_env = save_key!(writes.env, answered.pending_key, answered.env)
		save!(writes.config, answered.settings)
		{
			active: next,
			display: answered.settings.display,
			env: saved_env,
			api_key_env: answered.api_key_env,
		}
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

## A key entered during setup, held until the whole flow succeeds.
Key : {
	name : Str,
	value : Str,
}

## The answers, the ports for the new provider and URL, and its models.
Answered : {
	settings : Config.Setup,
	ports : Session.Ports,
	models : List(Models.Model),
	env : Env.Map,
	pending_key : Try(Key, [None]),
	api_key_env : Config.KeyEnv,
}

## The questions. `llama.cpp` asks for its server URL (Enter keeps the current
## one); OpenCode presets use their built-in URL (or the current one when the
## provider is unchanged). Ctrl+C while waiting asks for the URL again on
## llama.cpp, and cancels setup for OpenCode.
ask! : Session.Ports, Config.KeyEnv, Config.Display, Env.Map => Try(Answered, [Cancelled])
ask! = |ports, api_key_env, display, env| {
	provider = option!(View.provider_options, ports.endpoint.provider, View.setup_prompt)?
	current = ports.endpoint.provider
	override =
		if provider.name == current.name {
			api_key_env
		} else {
			Err(Unset)
		}
	asks_url =
		match provider.kind {
			LlamaCpp => True
			OpenCode => False
		}
	var $url =
		if provider.name == current.name {
			ports.endpoint.url
		} else {
			provider.default_url
		}
	var $vars = env
	var $pending = Err(None)
	missing = Provider.missing_key(provider, override, $vars)
	match missing {
		Ok(name) => {
			key = prompt_key!(provider, name)?
			$vars = Env.put($vars, name, key)
			$pending = Ok({ name, value: key })
		}
		Err(None) => {}
	}
	while True {
		url =
			if asks_url {
				Stdout.line!(View.url_question(provider, $url)) ?? {}
				input = read!(View.setup_prompt)?
				if (input.trim().is_empty()) $url else Input.server_url(input)
			} else {
				$url
			}
		headers =
			match Provider.auth_headers(provider, override, $vars) {
				Ok(found) => found
				Err(MissingKey(name)) => {
					Stdout.write!(Ansi.clear_line) ?? {}
					Stderr.line!(View.error(MissingKey(name))) ?? {}
					return Err(Cancelled)
				}
			}
		checked = { ..ports, endpoint: { url, provider, client: (ports.client_for)(url, headers) } }
		# A blank line, then the status line, which `connected` replaces.
		Stdout.write!("\n${View.checking(url)}") ?? {}
		match Server.connect!(checked, |e| Stdout.write!(View.setup_wait_event(e)) ?? {}) {
			Ok(models) => {
				Stdout.line!(View.connected(url, models.len())) ?? {}
				answers = ask_display!(display)?
				return Ok({
					settings: { provider, url, display: answers },
					ports: checked,
					models,
					env: $vars,
					pending_key: $pending,
					api_key_env: override,
				})
			}
			Err(Interrupted) => {
				Stdout.line!("") ?? {}
				if asks_url {
					$url = url
				} else {
					return Err(Cancelled)
				}
			}
			Err(err) => {
				Stdout.write!(Ansi.clear_line) ?? {}
				Stderr.line!(View.error_for(provider, err)) ?? {}
				if asks_url {
					$url = url
				} else {
					return Err(Cancelled)
				}
			}
		}
	}
}

## A required key, visible while typing; Enter on an empty line asks again and
## the entered line is erased after Enter.
prompt_key! : Provider.Profile, Str => Try(Str, [Cancelled])
prompt_key! = |provider, name| {
	while True {
		Stdout.line!(View.key_question(provider, name)) ?? {}
		input = read!(View.setup_prompt)?
		key = input.trim()
		Stdout.write!(Ansi.clear_above) ?? {}
		if !key.is_empty() {
			return Ok(key)
		}
	}
}

## Save a newly entered key to `.env` after the flow succeeded; a failure is
## printed and the in-memory env keeps the key for this run.
save_key! : Env.Save, Try(Key, [None]), Env.Map => Env.Map
save_key! = |env_save, pending, env|
	match pending {
		Err(None) => env
		Ok(key) =>
			match (env_save.set!)(key.name, key.value) {
				Ok(updated) => updated
				Err(EnvSaveFailed(message)) => {
					Stderr.write!(View.block(View.error(EnvSaveFailed(message)))) ?? {}
					env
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

## The model to use on the new provider or server: the current one if listed,
## else a pick. A provider change announces the destination host.
move! = |answered, save, active, provider_changed| {
	current = active.model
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
				if provider_changed {
					View.provider_switched(
						Provider.destination(answered.settings.provider, answered.settings.url),
						moved.model.name,
					)
				} else if moved.model.id == current.id {
					View.moved(moved.model.name, answered.settings.url)
				} else {
					View.switched(moved.model.name)
				}
			Stdout.line!(text) ?? {}
			Ok(moved)
		}
		Err(Interrupted) => Err(Cancelled)
		Err(err) => {
			Stdout.write!(Ansi.clear_line) ?? {}
			Stderr.line!(View.error_for(answered.ports.endpoint.provider, err)) ?? {}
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
canceled! = |active, display, env, api_key_env| {
	Stdout.write!("\n${View.block(View.settings_unchanged)}") ?? {}
	{ active, display, env, api_key_env }
}
