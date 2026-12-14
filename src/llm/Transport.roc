## The port through which the llm modules talk to a server. They build
## requests and read responses; the app supplies `send!`, which does the I/O.
Transport :: [].{
	Request : { method : [Get, Post], url : Str, body : Str }

	Response : { status : U16, body : Str }

	## `base_url` is the OpenAI-compatible root, e.g. `http://localhost:9931/v1`.
	## `send!` returns `Err(message)` when the server can't be reached.
	Client : { base_url : Str, send! : Request => Try(Response, Str) }
}
