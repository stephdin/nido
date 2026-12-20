## The port through which `llm/` talks to a server. The app supplies the I/O.
Transport :: [].{

	Request : {
		method : [Get, Post],
		url : Str,
		body : Str,
	}

	Response : { status : U16, body : Str }

	## Byte chunks that may end anywhere. `Interrupted` means Ctrl+C.
	Chunks : Stream(Try(List(U8), [Interrupted, Failed(Str)]))

	## The body streams on status 200, else it is `Rejected`, read whole.
	Streamed : [Streaming(Chunks), Rejected(Response)]

	## `base_url` is the OpenAI-compatible root, e.g. `http://127.0.0.1:9931/v1`.
	## `send!` waits for the whole body; `stream!` returns at the headers.
	## `Unreachable`: no server answers at that address.
	Client : {
		base_url : Str,
		send! : Request => Try(Response, [Unreachable, Failed(Str), Interrupted]),
		stream! : Request => Try(Streamed, [Failed(Str), Interrupted]),
	}
}
