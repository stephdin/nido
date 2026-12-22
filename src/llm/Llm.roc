import ./Chat
import ./Models
import ./Sse
import ./Transport

## A tiny client for OpenAI-compatible servers. All I/O goes through the
## `Transport.Client` port.
Llm :: [].{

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

	## Why `list_models!` failed. `Unreachable` carries the base URL.
	ListErr : [
		Unreachable(Str),
		TransportErr(Str),
		BadStatus(U16, Str),
		InvalidJson(Str),
		Interrupted,
	]

	## Why `load_model!` failed.
	LoadErr : [Unreachable(Str), TransportErr(Str), BadStatus(U16, Str), Interrupted]

	## What `stream!` calls for each event: with a state, the reply so far and the
	## event before it is added; it returns the next state.
	OnEvent(state) : state, Chat.Reply, Chat.Event => state

	## Stream the model's next answer.
	stream! : Transport.Client, Input, state, OnEvent(state) => Try(Completed, StreamErr)
	stream! = |client, input, state, on_event!| {
		chunks =
			match (client.stream!)(Chat.request(client.base_url, input)) {
				Ok(Streaming(body)) => body
				Ok(Rejected({ status, body })) => {
					return Err(BadStatus(status, body))
				}
				Err(Failed(msg)) => {
					return Err(TransportErr(msg))
				}
				Err(Interrupted) => {
					return Ok({ reply: Chat.empty, timings: Err(NoTimings), interrupted: True })
				}
			}

		var $rest = []
		var $state = state
		var $reply = Chat.empty
		var $timings = Err(NoTimings)
		for! item in chunks {
			bytes =
				match item {
					Ok(b) => b
					Err(Interrupted) => {
						return Ok({ reply: $reply, timings: $timings, interrupted: True })
					}
					Err(Failed(msg)) => {
						return Err(Broken($reply, Failed(msg)))
					}
				}
			fed =
				match Sse.feed($rest, bytes) {
					Ok(f) => f
					Err(err) => {
						return Err(Broken($reply, err))
					}
				}
			$rest = fed.rest

			for event in fed.events {
				parsed =
					match Chat.parse_event(event) {
						Ok(e) => e
						Err(err) => {
							return Err(Broken($reply, err))
						}
					}
				$state = on_event!($state, $reply, parsed)
				$reply = Chat.apply($reply, parsed.delta)
				if parsed.timings.is_ok() {
					$timings = parsed.timings
				}
			}
		}

		# A stream may end without a final blank line or newline.
		last =
			match Sse.finish($rest) {
				Ok(events) => events
				Err(err) => return Err(Broken($reply, err))
			}
		for event in last {
			parsed =
				match Chat.parse_event(event) {
					Ok(e) => e
					Err(err) => return Err(Broken($reply, err))
				}
			$state = on_event!($state, $reply, parsed)
			$reply = Chat.apply($reply, parsed.delta)
			if parsed.timings.is_ok() {
				$timings = parsed.timings
			}
		}

		Ok({ reply: $reply, timings: $timings, interrupted: False })
	}

	## Ask the server to load a model. It answers at once; see `Models.parse_load_response`.
	load_model! : Transport.Client, Str => Try({}, LoadErr)
	load_model! = |client, id| {
		response = send!(client, Models.load_request(client.base_url, id))?
		Models.parse_load_response(response)
	}

	## The server's models.
	list_models! : Transport.Client => Try(List(Models.Model), ListErr)
	list_models! = |client| {
		response = send!(client, Models.request(client.base_url))?
		models = Models.parse_response(response)?
		Ok(models)
	}
}

## `send!` with the errors as `Llm` reports them.
send! = |client, request|
	match (client.send!)(request) {
		Ok(response) => Ok(response)
		Err(Unreachable) => Err(Unreachable(client.base_url))
		Err(Failed(msg)) => Err(TransportErr(msg))
		Err(Interrupted) => Err(Interrupted)
	}
