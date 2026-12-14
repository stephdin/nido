import ./Chat
import ./Models
import ./Sse
import ./Transport

## A tiny client for OpenAI-compatible servers. All I/O goes through
## `client.send!`, so this module never touches the platform.
Llm :: [].{

	## Send the conversation and stream the model's next answer. Before each
	## delta is added, `on_delta!` gets the reply so far and the delta, so the
	## caller can print it. `tools` is a JSON array of tool definitions, or
	## `""` for none.
	##
	## Errors after the stream has started are `Broken`, with the partial
	## reply received until then.
	stream! : Transport.Client, { model : Str, messages : List(Chat.Message), tools : Str }, (Chat.Reply, Chat.Delta => {}) => Try(Chat.Reply, [TransportErr(Str), BadStatus(U16, Str), Broken(Chat.Reply, [Failed(Str), Interrupted, InvalidJson(Str), BadUtf8])])
	stream! = |client, input, on_delta!| {
		streamed = (client.stream!)(Chat.request(client.base_url, input)) ? TransportErr
		chunks =
			match streamed {
				Streaming(body) => body
				Rejected({ status, body }) => {
					return Err(BadStatus(status, body))
				}
			}
		var $rest = []
		var $reply = Chat.empty
		for! item in chunks {
			bytes =
				match item {
					Ok(b) => b
					Err(err) => {
						return Err(Broken($reply, err))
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
				delta =
					match Chat.parse_delta(event) {
						Ok(d) => d
						Err(err) => {
							return Err(Broken($reply, err))
						}
					}
				on_delta!($reply, delta)
				$reply = Chat.apply($reply, delta)
			}
		}
		Ok($reply)
	}

	## The models the server offers.
	list_models! : Transport.Client => Try(List(Models.Model), [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str)])
	list_models! = |client| {
		response = (client.send!)(Models.request(client.base_url)) ? TransportErr
		models = Models.parse_response(response)?
		Ok(models)
	}
}
