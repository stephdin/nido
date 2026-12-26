import ./Input
import ./Picker
import ./Print
import ./Read
import ./State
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

	## What start-up works with, and setup can change: the ports for the
	## configured provider, how answers show, the loaded env and the key variable
	## override.
	Ready : {
		ports : Session.Ports,
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## On first start, then writes `nido.conf` and `.env`. `Quit` is Ctrl+C or Ctrl+D.
	first! : State.World, Ready => Try(Ready, [Quit])
	first! = |world, { ports, display, env, api_key_env }| {
		Print.line!(View.setup_title)
		configured = {
			profile: ports.endpoint.provider,
			url: ports.endpoint.url,
			override: api_key_env,
		}
		answered =
			match ask!(ports, configured, display, env) {
				Ok(a) => a
				Err(Cancelled) => return Err(Quit)
			}
		saved_env = save_key!(world.env, answered.pending_key, answered.env)
		save!(world.config, answered.settings)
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
	change! : State.World, State.State => State.State
	change! = |world, state| {
		active = state.active
		Print.newline!()
		Print.line!(View.setup_title)
		answered =
			match ask!(active.ports, state.default.configured, state.display, state.env) {
				Ok(a) => a
				Err(Cancelled) => return cancelled!(state)
			}
		settings = answered.settings
		stays = State.talks_to(active.ports.endpoint, settings.provider, settings.url)
		next =
			if stays {
				active
			} else {
				provider_changed = settings.provider.name != active.ports.endpoint.provider.name
				match move!(answered, active, provider_changed) {
					Ok(moved) => moved
					Err(Cancelled) => return cancelled!(state)
				}
			}
		(world.config.model!)(next.model.id) ?? {}
		saved_env = save_key!(world.env, answered.pending_key, answered.env)
		save!(world.config, settings)
		if !stays {
			Print.text!(View.active_window_title(next))
		}

		changed = State.set_up(
			state,
			{
				active: next,
				listed: Models.find(answered.models, next.model.id).is_ok(),
				display: settings.display,
				env: saved_env,
				api_key_env: answered.api_key_env,
			},
		)
		State.save!(world, state, changed)
	}

	## `/provider` in a session: pick a preset, ask for a key the env lacks, then
	## pick a model there and load it. The configured provider keeps its URL and
	## key variable; another preset takes its built-in URL and default variable.
	## The active provider is only picked again when the conversation is `Away`
	## (a failed resume). Applies and saves only after a model is chosen; else
	## the state stays and the reason was printed.
	provider! : State.World, State.State => State.State
	provider! = |world, state| {
		active = state.active
		configured = state.default.configured
		Print.newline!()
		Print.line!(View.provider_title)
		chosen =
			match option!(
				View.provider_options,
				active.ports.endpoint.provider,
				View.setup_prompt,
			) {
				Ok(p) => p
				Err(Cancelled) => {
					Print.newline!()
					Print.block!(View.provider_unchanged)
					return state
				}
			}
		if chosen.name == active.ports.endpoint.provider.name and state.open.place == Here {
			Print.block!(View.already_using(chosen.label))
			return state
		}
		override = Provider.override_for(configured, chosen)
		var $vars = state.env
		var $pending = Err(None)
		match Provider.key_needed(chosen, override, $vars) {
			Needed(name) => {
				key =
					match prompt_key!(chosen, name) {
						Ok(found) => found
						Err(Cancelled) => {
							Print.newline!()
							Print.block!(View.provider_unchanged)
							return state
						}
					}
				$vars = Env.put($vars, name, key)
				$pending = Ok({ name, value: key })
			}
			Settled => {}
		}
		target =
			match Provider.target(configured, chosen, $vars) {
				Ok(found) => found
				Err(MissingKey(name)) => {
					Print.block!(View.error(MissingKey(name)))
					return state
				}
			}
		{ ports, models } =
			match Server.reach!(active.ports, target) {
				Ok(reached) => reached
				Err(err) => {
					Print.error!(View.error_for(chosen, err))
					return state
				}
			}
		model =
			match Picker.pick!(ports.endpoint, models, Err(None)) {
				Ok(m) => m
				Err(Failed) => return state
				Err(Cancelled) | Err(Quit) => {
					Print.newline!()
					Print.block!(View.provider_unchanged)
					return state
				}
			}
		# A blank line; the loading line and the result go below it.
		Print.newline!()
		match Server.select!(ports, model, Print.wait!) {
			Ok(selected) => {
				saved =
					(world.config.provider!)({
						provider: chosen.name,
						url: target.url,
						model: selected.model.id,
					})
				match saved {
					Ok({}) => {}
					Err(SaveFailed(msg)) => {
						Print.error!(View.error(SaveFailed(msg)))
					}
				}
				saved_env = save_key!(world.env, $pending, $vars)
				Print.line!(
					View.provider_switched(
						Provider.destination(chosen, target.url),
						selected.model.name,
					),
				)
				Print.text!(View.active_window_title(selected))

				moved = State.moved(
					state,
					{ active: selected, env: saved_env, api_key_env: override },
				)
				State.save!(world, state, moved)
			}
			Err(Interrupted) => {
				Print.line!(View.still_using(active.model.name))
				state
			}
			Err(err) => {
				Print.clear_line!()
				Print.error_line!(View.error_for(chosen, err))
				state
			}
		}
	}

	## `/tools`: the permission of each tool in turn, then saved. They apply
	## even if saving fails. Messages are printed here.
	tools! : State.World, State.State => State.State
	tools! = |world, state| {
		Print.newline!()
		Print.line!(View.tools_title)
		answered =
			match ask_permissions!(state.open.conversation.permissions) {
				Ok(p) => p
				Err(Cancelled) => {
					# Ctrl+C or Ctrl+D leave the cursor after the prompt.
					Print.newline!()
					Print.block!(View.tools_unchanged)
					return state
				}
			}
		match (world.config.permissions!)(answered) {
			Ok({}) => Print.block!(View.tools_saved)
			Err(SaveFailed(msg)) => Print.error!(View.error(SaveFailed(msg)))
		}
		State.save!(world, state, State.permitted(state, answered))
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

## The questions. `llama.cpp` asks for its server URL (Enter keeps the configured
## one); OpenCode presets use their built-in URL. `configured` is the
## provider, URL and key variable: the configured provider keeps them, another
## preset takes the built-in URL and default variable. Ctrl+C while waiting asks
## for the URL again on llama.cpp, and cancels setup for OpenCode.
ask! : Session.Ports, Provider.Configured, Config.Display, Env.Map => Try(Answered, [Cancelled])
ask! = |ports, configured, display, env| {
	provider = option!(View.provider_options, ports.endpoint.provider, View.setup_prompt)?
	override = Provider.override_for(configured, provider)
	asks_url =
		match provider.kind {
			LlamaCpp => True
			OpenCode => False
		}
	var $vars = env
	var $pending = Err(None)
	match Provider.key_needed(provider, override, $vars) {
		Needed(name) => {
			key = prompt_key!(provider, name)?
			$vars = Env.put($vars, name, key)
			$pending = Ok({ name, value: key })
		}
		Settled => {}
	}
	target =
		match Provider.target(configured, provider, $vars) {
			Ok(found) => found
			Err(MissingKey(name)) => {
				Print.error!(View.error(MissingKey(name)))
				return Err(Cancelled)
			}
		}
	var $url = target.url
	while True {
		url =
			if asks_url {
				Print.line!(View.url_question(provider, $url))
				input = read!(View.setup_prompt)?
				if (input.trim().is_empty()) $url else Input.server_url(input)
			} else {
				$url
			}
		checked = Session.endpoint_for(ports, { ..target, url })
		# A blank line, then the status line, which `connected` replaces.
		Print.newline!()
		Print.text!(View.checking(url))
		match Server.connect!(checked, |e| Print.text!(View.setup_wait_event(e))) {
			Ok(models) => {
				Print.line!(View.connected(url, models.len()))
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
				Print.newline!()
				if asks_url {
					$url = url
				} else {
					return Err(Cancelled)
				}
			}
			Err(err) => {
				Print.clear_line!()
				Print.error_line!(View.error_for(provider, err))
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
		Print.line!(View.key_question(provider, name))
		input = read!(View.setup_prompt)?
		key = input.trim()
		Print.clear_above!()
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
					Print.error!(View.error(EnvSaveFailed(message)))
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
	Print.line!(View.options(question, labels, chosen.first() ?? ""))
	while True {
		input = read!(prompt)?
		match Input.choice(items, input) {
			Chosen((_, _, value)) => return Ok(value)
			Empty => return Ok(current)
			Invalid => Print.line!(View.not_listed)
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
move! = |answered, active, provider_changed| {
	current = active.model
	model =
		match Server.start(answered.models, Ok(current.id)) {
			Ok(m) => m
			Err(Pick) =>
				match Picker.pick!(answered.ports.endpoint, answered.models, Err(None)) {
					Ok(m) => m
					Err(_) => return Err(Cancelled)
				}
		}
	# A blank line; the loading line and the result go below it.
	Print.newline!()
	match Server.select!(answered.ports, model, Print.wait!) {
		Ok(moved) => {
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
			Print.line!(text)
			Ok(moved)
		}
		Err(Interrupted) => Err(Cancelled)
		Err(err) => {
			Print.clear_line!()
			Print.error_line!(View.error_for(answered.ports.endpoint.provider, err))
			Err(Cancelled)
		}
	}
}

## A failure is printed; the settings still apply until nido quits.
save! : Config.Save, Config.Setup => {}
save! = |save, settings|
	match (save.settings!)(settings) {
		Ok({}) => Print.block!(View.settings_saved)
		Err(SaveFailed(msg)) => Print.error!(View.error(SaveFailed(msg)))
	}

## Ctrl+C leaves the cursor after a prompt or a status line.
cancelled! = |state| {
	Print.newline!()
	Print.block!(View.settings_unchanged)
	state
}
