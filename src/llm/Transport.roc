## The port through which `llm/` talks to a server. The app supplies the I/O.
Transport :: [].{

	Request : {
		method : [Get, Post],
		url : Str,
		body : Str,
		headers : List((Str, Str)),
	}

	Response : { status : U16, body : Str }

	## Byte chunks that may end anywhere. `Interrupted` means Ctrl+C.
	Chunks : Stream(Try(List(U8), [Interrupted, Failed(Str)]))

	## The body streams on status 200, else it is `Rejected`, read whole.
	Streamed : [Streaming(Chunks), Rejected(Response)]

	## `send!` waits for the whole body; `stream!` returns at the headers.
	## `Unreachable`: no server answers at that address. Static headers (auth)
	## live in the adapter's closures; per-request headers come on the request.
	Client : {
		send! : Request => Try(Response, [Unreachable, Failed(Str), Interrupted]),
		stream! : Request => Try(Streamed, [Failed(Str), Interrupted]),
	}
}
