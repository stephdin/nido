import ../Input
import ../Pick
import ../Print
import ../State
import ../views/ErrorView
import ../views/ListView
import ../views/View
import ../../agent/Server
import ../../agent/Session
import ../../config/Config
import ../../config/Env
import ../../llm/Models
import ../../llm/Provider

## `/setup` and the first start: the provider, its URL (checked right away), a
## required key and the display. Nothing is saved until every question is answered.
ConfigureSetup :: [].{

	## What start-up works with, and setup can change: the ports for the
	## configured provider, how answers show, the loaded env and the key variable
	## override.
	Ready : {
		ports : Session.Ports,
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## A key entered during setup, held until the whole flow succeeds.
	Key : {
		name : Str,
		value : Str,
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

	## In a session. On a new provider or server the current model stays if it is
	## listed there; else the user picks one.
	run! : State.World, State.State => State.State
	run! = |world, state| {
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

	## Where to connect for a provider, and what asking for its key settled.
	Keyed : {
		target : Provider.Target,
		env : Env.Map,
		pending_key : Try(Key, [None]),
		api_key_env : Config.KeyEnv,
	}

	## Asks for a required key the env lacks. `configured` keeps its URL and key
	## variable; another preset takes the built-in URL and default variable.
	## `Printed`: the key is still missing, and the error was printed.
	key! :
		Provider.Configured, Provider.Profile, Env.Map => Try(Keyed, [Cancelled, Printed])
	key! = |configured, provider, env| {
		api_key_env = Provider.override_for(configured, provider)
		(known, pending_key) =
			match Provider.key_needed(provider, api_key_env, env) {
				Needed(name) => {
					value = prompt_key!(provider, name)?
					(Env.put(env, name, value), Ok({ name, value }))
				}
				Settled => (env, Err(None))
			}
		match Provider.target(configured, provider, known) {
			Ok(target) => Ok({ target, env: known, pending_key, api_key_env })
			Err(MissingKey(name)) => {
				Print.error!(ErrorView.error(MissingKey(name)))
				Err(Printed)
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
						Print.error!(ErrorView.error(EnvSaveFailed(message)))
						env
					}
				}
		}
}

## The answers, the ports for the new provider and URL, and its models.
Answered : {
	settings : Config.Setup,
	ports : Session.Ports,
	models : List(Models.Model),
	env : Env.Map,
	pending_key : Try(ConfigureSetup.Key, [None]),
	api_key_env : Config.KeyEnv,
}

## A required key, visible while typing; Enter on an empty line asks again and
## the entered line is erased after Enter.
prompt_key! : Provider.Profile, Str => Try(Str, [Cancelled])
prompt_key! = |provider, name| {
	while True {
		Print.line!(View.key_question(provider, name))
		input = Pick.read!(ListView.setup_prompt)?
		key = input.trim()
		Print.clear_above!()
		if !key.is_empty() {
			return Ok(key)
		}
	}
}

## The questions, in order. `configured` is the provider, URL and key variable
## `nido.conf` has now.
ask! : Session.Ports, Provider.Configured, Config.Display, Env.Map => Try(Answered, [Cancelled])
ask! = |ports, configured, display, env| {
	current = ports.endpoint.provider
	provider = Pick.option!(ListView.provider_options, current, ListView.setup_prompt)?
	keyed = ConfigureSetup.key!(configured, provider, env) ? |_| Cancelled
	reached = reach!(ports, keyed.target)?
	answers = ask_display!(display)?
	Ok({
		settings: { provider, url: reached.ports.endpoint.url, display: answers },
		ports: reached.ports,
		models: reached.models,
		env: keyed.env,
		pending_key: keyed.pending_key,
		api_key_env: keyed.api_key_env,
	})
}

## The server, checked right away. `llama.cpp` asks for its URL (Enter keeps the
## one shown), and again after an error or Ctrl+C while waiting; OpenCode uses its
## built-in URL, and there both cancel the setup.
reach! : Session.Ports, Provider.Target => Try(Server.Reached, [Cancelled])
reach! = |ports, target| {
	provider = target.profile
	asks_url =
		match provider.kind {
			LlamaCpp => True
			OpenCode => False
		}
	var $url = target.url
	while True {
		if asks_url {
			Print.line!(View.url_question(provider, $url))
			input = Pick.read!(ListView.setup_prompt)?
			if !input.trim().is_empty() {
				$url = Input.server_url(input)
			}
		}
		url = $url
		checked = Session.endpoint_for(ports, { ..target, url })
		# A blank line, then the status line, which `connected` replaces.
		Print.newline!()
		Print.text!(View.checking(url))
		match Server.connect!(checked, |e| Print.text!(View.setup_wait_event(e))) {
			Ok(models) => {
				Print.line!(View.connected(url, models.len()))
				return Ok({ ports: checked, models })
			}
			Err(Interrupted) => Print.newline!()
			Err(err) => {
				Print.clear_line!()
				Print.error_line!(ErrorView.error_for(provider, err))
			}
		}
		if !asks_url {
			return Err(Cancelled)
		}
	}
}

## The display questions; Enter keeps what `display` has.
ask_display! : Config.Display => Try(Config.Display, [Cancelled])
ask_display! = |display| {
	prompt = ListView.setup_prompt
	statistics = Pick.option!(ListView.statistics_options, display.statistics, prompt)?
	thinking = Pick.option!(ListView.thinking_options, display.thinking, prompt)?
	Ok({ statistics, thinking })
}

## The model to use on the new provider or server: the current one if listed,
## else a pick. A provider change announces the destination host.
move! = |answered, active, provider_changed| {
	current = active.model
	model =
		match Server.start(answered.models, Ok(current.id)) {
			Ok(m) => m
			Err(Pick) =>
				match Pick.model!(answered.ports.endpoint, answered.models, Err(None)) {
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
			Print.error_line!(ErrorView.error_for(answered.ports.endpoint.provider, err))
			Err(Cancelled)
		}
	}
}

## A failure is printed; the settings still apply until nido quits.
save! : Config.Save, Config.Setup => {}
save! = |save, settings|
	match (save.settings!)(settings) {
		Ok({}) => Print.block!(View.settings_saved)
		Err(SaveFailed(msg)) => Print.error!(ErrorView.error(SaveFailed(msg)))
	}

## Ctrl+C leaves the cursor after a prompt or a status line.
cancelled! = |state| {
	Print.newline!()
	Print.block!(View.settings_unchanged)
	state
}
