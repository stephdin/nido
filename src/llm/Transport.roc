## The port through which the llm modules talk to a server. They build
## requests and read responses; the app supplies `send!` and `stream!`, which
## do the I/O.
Transport :: [].{
	Request : { method : [Get, Post], url : Str, body : Str }

	Response : { status : U16, body : Str }

	## The body of a streamed response, as byte chunks that may end anywhere.
	## `Interrupted` means Ctrl+C; `Failed` ends the stream.
	Chunks : Stream(Try(List(U8), [Interrupted, Failed(Str)]))

	## A streamed request either streams its body (status 200) or is
	## `Rejected` with the status and the whole body.
	Streamed : [Streaming(Chunks), Rejected(Response)]

	## `base_url` is the OpenAI-compatible root, e.g. `http://127.0.0.1:9931/v1`.
	## `send!` returns `Err(message)` when the server can't be reached, and
	## waits for the whole body. `stream!` returns as soon as the status and
	## headers arrive, or `Interrupted` on Ctrl+C before that.
	Client : { base_url : Str, send! : Request => Try(Response, Str), stream! : Request => Try(Streamed, [Failed(Str), Interrupted]) }
}
