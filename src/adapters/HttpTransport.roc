import http.Request
import http.Response
import pf.Http
import pf.Signal
import ../llm/Transport

Headers : List((Str, Str))

SendErr : [Unreachable, Failed(Str), Interrupted]

StreamErr : [Failed(Str), Interrupted]

## `Transport.Client`, with basic-cli's Http.
HttpTransport :: [].{

	## A client for the server at `base_url`, adding `headers` to every request.
	client : { base_url : Str, headers : Headers } -> Transport.Client
	client = |{ base_url: _, headers }| {
		send!: |req| send!(req, headers),
		stream!: |req| stream!(req, headers),
	}
}

## basic-cli reports a refused connection as `Other`; only that counts as
## unreachable, so other transport errors are shown as failures.
send! : Transport.Request, Headers => Try(Transport.Response, SendErr)
send! = |req, headers| {
	response =
		match Http.send!(to_http(req, headers), {}) {
			Ok(r) => r
			Err(Interrupted) => {
				acknowledge!()
				return Err(Interrupted)
			}
			Err(HttpErr(NetworkError)) => return Err(Unreachable)
			Err(HttpErr(Other(message))) if refused(Str.from_utf8(message) ?? "") => {
				return Err(Unreachable)
			}
			Err(err) => return Err(Failed(failure(req, err)))
		}
	body = Str.from_utf8(Response.body(response)) ? |_| Failed(bad_utf8(req))
	Ok({ status: Response.status(response), body })
}

## No idle timeout: loading a model or reading a long prompt can take minutes.
stream! : Transport.Request, Headers => Try(Transport.Streamed, StreamErr)
stream! = |req, headers| {
	request = to_http(req, headers)
	response =
		Http.send_streaming!(request, { idle_timeout: NoTimeout }) ? |err| stream_err!(req, err)

	status = response.status()
	if status != 200 {
		bytes = response.read_to_end!(NoLimit) ? |err| stream_err!(req, err)
		body = Str.from_utf8(bytes) ? |_| Failed(bad_utf8(req))
		return Ok(Rejected({ status, body }))
	}

	chunks = response.chunks().map(
		|item|
			match item {
				Ok(bytes) => Ok(bytes)
				Err(Interrupted) => {
					acknowledge!()
					Err(Interrupted)
				}
				Err(HttpErr(err)) => Err(Failed(broke_off(req, HttpErr(err))))
			},
	)
	Ok(Streaming(chunks))
}

## While a Ctrl+C is pending, every blocking call fails, printing included,
## so it is acknowledged right where it is noticed.
acknowledge! = || {
	_ = Signal.poll!()
}

stream_err! = |req, err|
	match err {
		Interrupted => {
			acknowledge!()
			Interrupted
		}
		_ => Failed(failure(req, err))
	}

to_http = |req, headers| {
	all = headers.concat(req.headers)
	match req.method {
		Get => add_headers(Request.from_method(GET).with_uri(req.url), all)
		Post =>
			add_headers(
				Request.from_method(POST)
					.with_uri(req.url)
					.add_header("Content-Type", "application/json")
					.with_body(Str.to_utf8(req.body)),
				all,
			)
	}
}

## The same request with each header added.
add_headers = |request, headers| {
	var $request = request
	for (name, value) in headers {
		$request = $request.add_header(name, value)
	}
	$request
}

failure = |req, err| "Could not reach ${req.url}: ${describe(err)}"

broke_off = |req, err| "The answer from ${req.url} broke off: ${describe(err)}"

bad_utf8 = |req| "The answer from ${req.url} is not valid UTF-8."

## Basic-cli reports a refused connection in `Other`, with the OS message or a
## generic client connect error.
refused : Str -> Bool
refused = |message| {
	lower = message.with_ascii_lowercased()
	lower.contains("connection refused")
		or lower.contains("actively refused")
		or lower.contains("no connection could be made")
		or lower.contains("os error 10061")
		or lower.contains("client error (connect)")
}

## `Other` carries a UTF-8 message.
describe = |err|
	match err {
		HttpErr(Other(bytes)) => Str.from_utf8(bytes) ?? "unknown error"
		HttpErr(Timeout) => "timed out"
		Interrupted => "interrupted"
		_ => Str.inspect(err)
	}

# Tests

expect refused("Connection refused (os error 111)")

expect refused("No connection could be made because the target machine actively refused it. (os error 10061)")

expect refused("something (os error 10061)")

expect refused("client error (Connect)")

expect !refused("the host limited a chunk read")
