import ./Print
import ./views/ErrorView
import ../agent/Session
import ../agent/Tools
import ../agent/Transcript
import ../config/Config
import ../config/Env
import ../llm/Llm
import ../llm/Provider
import ../llm/Transport

## What nido remembers while it runs, and every way that changes. A command
## names what happened (`switched`, `resumed`); only this module sets `place`,
## `saved` and the default.
State :: [].{

	## What never changes: where settings, keys and conversations are saved.
	World : {
		config : Config.Save,
		env : Env.Save,
		store : Transcript.Store,
	}

	## Everything that can change. `active` is always an endpoint that worked.
	## `store_warned`: a failed save was reported, once per run.
	State : {
		active : Session.Active,
		open : Open,
		default : Default,
		display : Config.Display,
		env : Env.Map,
		store_warned : Bool,
	}

	## The open conversation. `saved` is `Ok(number)` once it has a row. `Here`:
	## it is on the active provider and model. `Away`: a resume could not reach
	## its provider and model, so nothing is sent until the user switches.
	Open : {
		conversation : Session.Conversation,
		saved : Try(U64, [Unsaved]),
		place : [Here, Away],
	}

	## The configured default in `nido.conf`: the provider, URL and key override
	## there, and its preferred model. `/new` goes back to it. `/resume` can move
	## `active` away from it.
	Default : {
		configured : Provider.Configured,
		preferred : Try(Str, [Unset]),
	}

	## What start-up settled, for the first state.
	Started : {
		active : Session.Active,
		conversation : Session.Conversation,
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
		store_warned : Bool,
	}

	## What `/provider` settled: the endpoint and model picked, the env with any
	## new key and the key variable override to keep.
	Moved : {
		active : Session.Active,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## What `/setup` settled. `listed`: the server it reached lists the active
	## model.
	Answered : {
		active : Session.Active,
		listed : Bool,
		display : Config.Display,
		env : Env.Map,
		api_key_env : Config.KeyEnv,
	}

	## The first state: a new conversation on the configured default.
	started : Started -> State.State
	started = |{ active, conversation, display, env, api_key_env, store_warned }| {
		{
			active,
			open: { conversation, saved: Err(Unsaved), place: Here },
			default: default_of(active, api_key_env),
			display,
			env,
			store_warned,
		}
	}

	## `/new`: another conversation, not saved yet.
	renewed : State.State, Session.Active, Session.Conversation -> State.State
	renewed = |state, active, conversation| {
		{ ..state, active, open: { conversation, saved: Err(Unsaved), place: Here } }
	}

	## `/model`: the conversation goes on with another model of the active
	## provider. It becomes the preferred one only on the configured provider: a
	## resume may have moved to one whose models `nido.conf` can't name.
	switched : State.State, Session.Active -> State.State
	switched = |state, active| {
		default =
			if on_configured(state) {
				{ ..state.default, preferred: Ok(active.model.id) }
			} else {
				state.default
			}
		following({ ..state, default }, active)
	}

	## `/provider`: the conversation goes on there, and it is the new default.
	moved : State.State, Moved -> State.State
	moved = |state, { active, env, api_key_env }|
		following({ ..state, env, default: default_of(active, api_key_env) }, active)

	## `/setup`: the answers are the new default. On another provider or URL the
	## conversation goes on there. On the same one, a conversation that was `Away`
	## is back if it was saved on the active pair and its model is still listed.
	set_up : State.State, Answered -> State.State
	set_up = |state, { active, listed, display, env, api_key_env }| {
		now = { ..state, display, env, default: default_of(active, api_key_env) }
		endpoint = active.ports.endpoint
		if !talks_to(state.active.ports.endpoint, endpoint.provider, endpoint.url) {
			following(now, active)
		} else if listed and on_pair(active, state.open.conversation) {
			{ ..now, open: { ..state.open, place: Here } }
		} else {
			now
		}
	}

	## `/tools`: the open conversation with other permissions.
	permitted : State.State, Session.Permissions -> State.State
	permitted = |state, permissions| {
		conversation = Session.with_permissions(state.active, state.open.conversation, permissions)
		{ ..state, open: { ..state.open, conversation } }
	}

	## `/resume` reached the saved provider and model, now `active`.
	resumed : State.State, Session.Active, Transcript.Stored -> State.State
	resumed = |state, active, stored|
		{ ..state, active, open: reopened(state, active, stored, Here) }

	## `/resume` did not: the conversation is open, the old endpoint stays active.
	away : State.State, Transcript.Stored -> State.State
	away = |state, stored|
		{ ..state, open: reopened(state, state.active, stored, Away) }

	## A turn ended: the conversation with it.
	answered : State.State, Session.Conversation -> State.State
	answered = |state, conversation|
		{ ..state, open: { ..state.open, conversation } }

	## Whether the active endpoint is the configured one.
	on_configured : State.State -> Bool
	on_configured = |state| {
		configured = state.default.configured
		talks_to(state.active.ports.endpoint, configured.profile, configured.url)
	}

	## Whether `/new` can stay on the active endpoint and model.
	on_default : State.State -> Bool
	on_default = |state|
		on_configured(state) and state.default.preferred == Ok(state.active.model.id)

	## Whether `endpoint` is this provider at this URL.
	talks_to : Llm.Endpoint, Provider.Profile, Str -> Bool
	talks_to = |endpoint, profile, url|
		endpoint.provider.name == profile.name and endpoint.url == url

	## Saves the conversation if it changed between the two states, and returns
	## the second with `saved` up to date. The first failed save prints a warning;
	## nido goes on without.
	save! : World, State.State, State.State => State.State
	save! = |world, before, after| {
		if !needs_save(before.open.conversation, after.open.conversation) {
			return after
		}
		ports = after.active.ports
		saved = (world.store.save!)({
			id: after.open.saved,
			conversation: after.open.conversation,
			folder: ports.project.folder,
			now_ms: (ports.clock.ms!)(),
		})
		match saved {
			Ok(id) => { ..after, open: { ..after.open, saved: Ok(id) } }
			Err(StoreErr(message)) => {
				if !after.store_warned {
					Print.error!(ErrorView.sessions_save_failed(message))
				}
				{ ..after, store_warned: True }
			}
		}
	}
}

## The default once `nido.conf` says what is active now.
default_of : Session.Active, Config.KeyEnv -> State.Default
default_of = |active, api_key_env| {
	{
		configured: {
			profile: active.ports.endpoint.provider,
			url: active.ports.endpoint.url,
			override: api_key_env,
		},
		preferred: Ok(active.model.id),
	}
}

## The state on `active`, the open conversation moved there too.
following : State.State, Session.Active -> State.State
following = |state, active| {
	conversation = Session.following(active, state.open.conversation)
	{ ..state, active, open: { ..state.open, conversation, place: Here } }
}

## A loaded conversation. The permissions in use win over the saved ones.
reopened : State.State, Session.Active, Transcript.Stored, [Here, Away] -> State.Open
reopened = |state, active, stored, place| {
	permissions = state.open.conversation.permissions
	conversation =
		if stored.conversation.permissions == permissions {
			stored.conversation
		} else {
			Session.with_permissions(active, stored.conversation, permissions)
		}
	{ conversation, saved: Ok(stored.id), place }
}

## Whether the conversation was saved on `active`'s provider and model.
on_pair : Session.Active, Session.Conversation -> Bool
on_pair = |active, conversation|
	conversation.provider == active.ports.endpoint.provider.name
		and conversation.model == active.model.id

## A conversation gets no row before its first message, only the system prompt.
needs_save : Session.Conversation, Session.Conversation -> Bool
needs_save = |before, after| after != before and after.messages.len() > 1

# Tests

client : Transport.Client
client = {
	send!: |_| Err(Interrupted),
	stream!: |_| Err(Interrupted),
}

ports : Provider.Profile, Str -> Session.Ports
ports = |provider, url| {
	{
		endpoint: { url, provider, client },
		client_for: |_| client,
		files: {
			read_file!: |_| Err(Other("")),
			list_dir!: |_| Err(Other("")),
			write_file!: |_, _| Err(Other("")),
			walk!: |_| Err(Other("")),
			delete!: |_| Err(Other("")),
			move!: |_, _| Err(Other("")),
		},
		shell: { name: "sh", run!: |_, _, _| Err(Failed("")) },
		clock: { now!: || "", ms!: || 0, sleep!: |_| Ok({}) },
		random: { seed_u64!: || Ok(1) },
		project: { folder: "/nest", os: "Linux" },
		approve!: |_| Stop,
	}
}

on : Provider.Profile, Str, Str -> Session.Active
on = |provider, url, id| {
	model = { id, name: id, status: Loaded, context_size: Err(Unknown), chat: True }
	{ ports: ports(provider, url), model }
}

llama : Str -> Session.Active
llama = |id| on(Provider.llama_cpp, "u", id)

go : Str -> Session.Active
go = |id| on(Provider.opencode_go, "g", id)

talk : Str, Str -> Session.Conversation
talk = |provider, model| {
	{
		session_id: "ses_0000000000000001",
		provider,
		model,
		messages: [System("rules"), User("Hello")],
		allowed: ["write_file"],
		read: [],
		started: "2026-12-23T00:00:00Z",
		permissions: Tools.defaults,
		instructions: Err(Missing),
	}
}

stored : U64, Session.Conversation -> Transcript.Stored
stored = |id, conversation| { id, conversation, folder: "/nest", created_ms: 0, updated_ms: 0 }

first : State.State
first = State.started({
	active: llama("a"),
	conversation: talk("llama.cpp", "a"),
	display: { statistics: True, thinking: Full },
	env: [],
	api_key_env: Ok("KEY"),
	store_warned: False,
})

# Where a conversation is and whether it can be sent, in one line.
place_of : State.State -> Str
place_of = |{ open, .. }| {
	place =
		match open.place {
			Here => "here"
			Away => "away"
		}
	"${place} on ${open.conversation.provider} · ${open.conversation.model}"
}

expect place_of(first) == "here on llama.cpp · a"

expect State.on_default(first)

expect first.default.configured.override == Ok("KEY")

# `/new` starts unsaved.
expect {
	next = State.renewed(State.resumed(first, go("m"), stored(7, talk("opencode-go", "m"))), llama("a"), talk("llama.cpp", "a"))
	next.open.saved == Err(Unsaved) and place_of(next) == "here on llama.cpp · a"
}

# `/model` moves the conversation and the preferred model.
expect {
	next = State.switched(first, llama("b"))
	place_of(next) == "here on llama.cpp · b" and State.on_default(next)
}

# After a resume onto another provider it leaves the configured default alone.
expect {
	elsewhere = State.resumed(first, go("m"), stored(7, talk("opencode-go", "m")))
	next = State.switched(elsewhere, go("n"))
	place_of(next) == "here on opencode-go · n"
		and next.default.preferred == Ok("a")
		and next.default.configured.profile.name == "llama.cpp"
}

# `/provider` makes its choice the default and keeps the row.
expect {
	next = State.moved(State.resumed(first, llama("a"), stored(7, talk("llama.cpp", "a"))), { active: go("m"), env: [("K", "v")], api_key_env: Err(Unset) })
	place_of(next) == "here on opencode-go · m"
		and State.on_default(next)
		and next.default.configured.override == Err(Unset)
		and next.env == [("K", "v")]
		and next.open.saved == Ok(7)
}

# A failed resume is away, even on the active pair; the endpoint stays.
expect {
	next = State.away(first, stored(7, talk("llama.cpp", "a")))
	place_of(next) == "away on llama.cpp · a" and next.open.saved == Ok(7) and State.on_default(next)
}

expect place_of(State.away(first, stored(7, talk("opencode-go", "m")))) == "away on opencode-go · m"

# The same model again brings it back.
expect place_of(State.switched(State.away(first, stored(7, talk("llama.cpp", "a"))), llama("a"))) == "here on llama.cpp · a"

# `/setup` brings it back on the active pair with its model listed, else not.
answers : Session.Active, Bool -> State.Answered
answers = |active, listed| {
	{
		active,
		listed,
		display: { statistics: False, thinking: Full },
		env: [],
		api_key_env: Err(Unset),
	}
}

expect place_of(State.set_up(State.away(first, stored(7, talk("llama.cpp", "a"))), answers(llama("a"), True))) == "here on llama.cpp · a"

expect place_of(State.set_up(State.away(first, stored(7, talk("llama.cpp", "a"))), answers(llama("a"), False))) == "away on llama.cpp · a"

expect place_of(State.set_up(State.away(first, stored(7, talk("opencode-go", "m"))), answers(llama("a"), True))) == "away on opencode-go · m"

# Another URL or provider takes the conversation along.
expect place_of(State.set_up(State.away(first, stored(7, talk("opencode-go", "m"))), answers(on(Provider.llama_cpp, "v", "a"), True))) == "here on llama.cpp · a"

expect place_of(State.set_up(first, answers(go("m"), True))) == "here on opencode-go · m"

expect !State.set_up(first, answers(llama("a"), True)).display.statistics

# A resume keeps a conversation as saved unless the permissions changed since.
expect State.resumed(first, llama("a"), stored(7, talk("llama.cpp", "a"))).open.conversation == talk("llama.cpp", "a")

expect {
	denied = [{ tool: "edit_file", permission: Deny }]
	next = State.resumed(State.permitted(first, denied), llama("a"), stored(7, talk("llama.cpp", "a")))
	next.open.conversation.permissions == denied and next.open.conversation.allowed.is_empty()
}

# The provider and the URL both count.
expect State.talks_to(llama("a").ports.endpoint, Provider.llama_cpp, "u")

expect !State.talks_to(llama("a").ports.endpoint, Provider.llama_cpp, "v")

expect !State.talks_to(llama("a").ports.endpoint, Provider.opencode_go, "u")

# Saving: only a change, and not before the first message.
expect needs_save(talk("llama.cpp", "a"), talk("llama.cpp", "b"))

expect !needs_save(talk("llama.cpp", "a"), talk("llama.cpp", "a"))

expect !needs_save(talk("llama.cpp", "a"), { ..talk("llama.cpp", "b"), messages: [System("rules")] })
