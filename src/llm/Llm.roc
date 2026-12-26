import ./Chat
import ./Models
import ./Provider
import ./Sse
import ./Transport

## A tiny client for OpenAI-compatible servers. All I/O goes through the
## `Transport.Client` port.
Llm :: [].{

	## Where requests go: the server URL, its provider profile and its client.
	Endpoint : {
		url : Str,
		provider : Provider.Profile,
		client : Transport.Client,
	}

	## What to ask the model.
	Input : Chat.Input

	## The reply, the server's timings, and whether Ctrl+C cut it off.
	Completed : {
		reply : Chat.Reply,
		timings : Try(Chat.Timings, [NoTimings]),
		interrupted : Bool,
	}

	## `Broken` carries the reply received before the stream broke off.
	StreamErr : [
		TransportErr(Str),
		BadStatus(U16, Str),
		Broken(Chat.Reply, [Failed(Str), InvalidJson(Str), BadUtf8, ServerErr(Str)]),
	]

	## What can go wrong with any plain request; each call adds its own.
	## `Unreachable` carries the base URL.
	Failure(others) : [
		Unreachable(Str),
		TransportErr(Str),
		BadStatus(U16, Str),
		Interrupted,
		..others,
	]

	## Why `list_models!` failed.
	ListErr : Failure([InvalidJson(Str)])

	## Why `load_model!` failed.
	LoadErr : Failure([])

	## What `stream!` calls for each event: with a state, the reply so far and the
	## event before it is added; it returns the next state.
	OnEvent(state) : state, Chat.Reply, Chat.Event => state

	## Stream the model's next answer.
	stream! : Endpoint, Input, state, OnEvent(state) => Try(Completed, StreamErr)
	stream! = |endpoint, input, state, on_event!| {
		chunks =
			match (endpoint.client.stream!)(Chat.request(endpoint.provider, endpoint.url, input)) {
				Ok(Streaming(body)) => body
				Ok(Rejected({ status, body })) => return Err(BadStatus(status, body))
				Err(Failed(msg)) => return Err(TransportErr(msg))
				Err(Interrupted) => return Ok(interrupted(start(state)))
			}

		var $rest = []
		var $now = start(state)
		for! item in chunks {
			bytes =
				match item {
					Ok(b) => b
					Err(Interrupted) => return Ok(interrupted($now))
					Err(Failed(msg)) => return Err(Broken($now.reply, Failed(msg)))
				}
			fed = Sse.feed($rest, bytes) ? |err| Broken($now.reply, err)
			$rest = fed.rest
			for event in fed.events {
				$now = step!($now, event, on_event!)?
			}
		}

		# A stream may end without a final blank line or newline.
		last = Sse.finish($rest) ? |err| Broken($now.reply, err)
		for event in last {
			$now = step!($now, event, on_event!)?
		}

		Ok({ reply: $now.reply, timings: $now.timings, interrupted: False })
	}

	## Ask the server to load a model. It answers at once; see `Models.parse_load_response`.
	load_model! : Endpoint, Str => Try({}, LoadErr)
	load_model! = |endpoint, id| {
		response = send!(endpoint, Models.load_request(endpoint.url, id))?
		Models.parse_load_response(response)
	}

	## The server's models.
	list_models! : Endpoint => Try(List(Models.Model), ListErr)
	list_models! = |endpoint| {
		response = send!(endpoint, Models.request(endpoint.provider, endpoint.url))?
		models = Models.parse_response(response)?
		Ok(models)
	}
}

## A stream so far: the caller's state, the reply and the latest timings.
Progress(state) : {
	state : state,
	reply : Chat.Reply,
	timings : Try(Chat.Timings, [NoTimings]),
}

start : state -> Progress(state)
start = |state| { state, reply: Chat.empty, timings: Err(NoTimings) }

## What a stream cut off by Ctrl+C leaves.
interrupted : Progress(state) -> Llm.Completed
interrupted = |{ reply, timings, .. }| { reply, timings, interrupted: True }

## One event: the caller sees it with the reply before it, then it is added.
step! : Progress(state), Str, Llm.OnEvent(state) => Try(Progress(state), Llm.StreamErr)
step! = |{ state, reply, timings }, event, on_event!| {
	parsed = Chat.parse_event(event) ? |err| Broken(reply, err)
	Ok({
		state: on_event!(state, reply, parsed),
		reply: Chat.apply(reply, parsed.delta),
		timings: if (parsed.timings.is_ok()) parsed.timings else timings,
	})
}

## `send!` with the errors as `Llm` reports them.
send! = |endpoint, request|
	match (endpoint.client.send!)(request) {
		Ok(response) => Ok(response)
		Err(Unreachable) => Err(Unreachable(endpoint.url))
		Err(Failed(msg)) => Err(TransportErr(msg))
		Err(Interrupted) => Err(Interrupted)
	}
