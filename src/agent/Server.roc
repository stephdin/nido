import ./Session
import ../llm/Llm
import ../llm/Models
import ../llm/Provider

## The server's side of a session: wait for it to answer, find the preferred
## model, load one and wait until it is ready.
Server :: [].{

	## Waiting for the server (`ServerDown`, then `StillDown` after each check, then
	## `ServerUp`) or for a model (`Loading`). The numbers are seconds waited.
	WaitEvent : [ServerDown(Str, Provider.Profile), StillDown(U64), ServerUp, Loading(Str, U64)]

	## An endpoint that answered: the ports that talk to it and its models.
	Reached : {
		ports : Session.Ports,
		models : List(Models.Model),
	}

	## Why `connect!` failed: like `Llm.ListErr`, but only `waits` providers retry.
	ConnectErr : [
		Unreachable(Str),
		TransportErr(Str),
		BadStatus(U16, Str),
		InvalidJson(Str),
		Interrupted,
	]

	## Why `select!` failed: like `Llm.ListErr`, or the model didn't load.
	SelectErr : [
		LoadFailed(Str),
		Unreachable(Str),
		TransportErr(Str),
		BadStatus(U16, Str),
		InvalidJson(Str),
		Interrupted,
	]

	## The server's models. While no server answers, check every second until
	## one does or Ctrl+C.
	connect! : Session.Ports, (WaitEvent => {}) => Try(List(Models.Model), ConnectErr)
	connect! = |ports, on_event!| {
		var $down_since = Err(Up)
		while True {
			match Llm.list_models!(ports.endpoint) {
				Ok(models) => {
					match $down_since {
						Ok(_) => on_event!(ServerUp)
						Err(Up) => {}
					}
					return Ok(Models.chat_only(models))
				}
				Err(Unreachable(url)) => {
					if !ports.endpoint.provider.waits {
						return Err(Unreachable(url))
					}
					match $down_since {
						Ok(since) => on_event!(StillDown(((ports.clock.ms!)() - since) // 1000))
						Err(Up) => {
							on_event!(ServerDown(url, ports.endpoint.provider))
							$down_since = Ok((ports.clock.ms!)())
						}
					}
					(ports.clock.sleep!)(1000)?
				}
				# One by one: `Err(other)` would still include `Unreachable`.
				Err(TransportErr(msg)) => return Err(TransportErr(msg))
				Err(BadStatus(code, body)) => return Err(BadStatus(code, body))
				Err(InvalidJson(msg)) => return Err(InvalidJson(msg))
				Err(Interrupted) => return Err(Interrupted)
			}
		}
	}

	## The preferred model if the server has it, whatever its status. Else the user picks.
	start : List(Models.Model), Try(Str, [Unset]) -> Try(Models.Model, [Pick])
	start = |models, preferred|
		match preferred {
			Ok(id) => Models.find(models, id).map_err(|_| Pick)
			Err(Unset) => Err(Pick)
		}

	## Load the model if needed and wait until it is loaded (checking every second).
	## Ctrl+C stops the waiting, not the load. Providers that don't load models
	## return `Active` at once.
	select! : Session.Ports, Models.Model, (WaitEvent => {}) => Try(Session.Active, SelectErr)
	select! = |ports, model, on_event!| {
		if !ports.endpoint.provider.loads {
			return Ok({ ports, model })
		}
		requested =
			match model.status {
				Unloaded => True
				_ => False
			}
		if requested {
			match Llm.load_model!(ports.endpoint, model.id) {
				Ok({}) => {}
				# Loaded or loading meanwhile: the checks below see it.
				Err(BadStatus(400, _)) => {}
				Err(err) => return Err(err)
			}
		}

		started = (ports.clock.ms!)()
		var $current = model
		var $waiting = requested
		while True {
			match load_step($current, $waiting) {
				Ready => return Ok({ ports, model: $current })
				Failed => return Err(LoadFailed(model.name))
				Wait => {
					on_event!(Loading(model.name, ((ports.clock.ms!)() - started) // 1000))
					(ports.clock.sleep!)(1000)?
					models = Llm.list_models!(ports.endpoint)?
					$current = Models.find(models, model.id) ? |_| LoadFailed(model.name)
					$waiting = requested and in_grace((ports.clock.ms!)() - started)
				}
			}
		}
	}

	## `target`'s models, asked once: no waiting for a server that is down.
	reach! : Session.Ports, Provider.Target => Try(Reached, Llm.ListErr)
	reach! = |ports, target| {
		there = Session.endpoint_for(ports, target)
		models = models!(there)?
		Ok({ ports: there, models })
	}

	## The active endpoint's models, asked once.
	models! : Session.Ports => Try(List(Models.Model), Llm.ListErr)
	models! = |ports| Llm.list_models!(ports.endpoint).map_ok(Models.chat_only)
}

## A requested load may still show `unloaded` while it starts.
load_grace_ms : U64
load_grace_ms = 5000

in_grace : U64 -> Bool
in_grace = |elapsed_ms| elapsed_ms < load_grace_ms

load_step : Models.Model, Bool -> [Ready, Wait, Failed]
load_step = |model, waiting|
	match model.status {
		Loaded => Ready
		Loading => Wait
		_ => if (waiting) Wait else Failed
	}

# Tests

m = |id, status| { id, name: id, status, context_size: Err(Unknown), chat: True }

expect Server.start([m("a", Loaded), m("b", Unloaded)], Ok("b")) == Ok(m("b", Unloaded))

expect Server.start([m("a", Loaded)], Ok("gone")) == Err(Pick)

expect Server.start([m("a", Loaded)], Err(Unset)) == Err(Pick)

expect load_step(m("a", Loaded), False) == Ready

expect load_step(m("a", Loading), False) == Wait

expect load_step(m("a", Unloaded), True) == Wait

expect load_step(m("a", Unloaded), False) == Failed

expect load_step(m("a", Unsupported), False) == Failed

expect in_grace(0)

expect in_grace(load_grace_ms - 1)

expect !in_grace(load_grace_ms)
