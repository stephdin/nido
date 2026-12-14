import ./Chat
import ./Models
import ./Transport

## A tiny client for OpenAI-compatible servers. All I/O goes through
## `client.send!`, so this module never touches the platform.
Llm :: [].{

	## Send the conversation and return the model's next answer.
	## `tools` is a JSON array of tool definitions, or `""` for none.
	complete! : Transport.Client, { model : Str, messages : List(Chat.Message), tools : Str } => Try(Chat.Reply, [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str), NoChoices])
	complete! = |client, input| {
		response = (client.send!)(Chat.request(client.base_url, input)) ? TransportErr
		reply = Chat.parse_response(response)?
		Ok(reply)
	}

	## The models the server offers.
	list_models! : Transport.Client => Try(List(Models.Model), [TransportErr(Str), BadStatus(U16, Str), InvalidJson(Str)])
	list_models! = |client| {
		response = (client.send!)(Models.request(client.base_url)) ? TransportErr
		models = Models.parse_response(response)?
		Ok(models)
	}
}
