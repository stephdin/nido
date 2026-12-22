import http.Request
import http.Response
import pf.Http
import pf.Signal
import ../llm/Transport

## `Transport.Client`, with basic-cli's Http.
HttpTransport :: [].{

	## A client for the server at `base_url`.
	client : Str -> Transport.Client
	client = |base_url| { base_url, send!, stream! }
}

## basic-cli reports a refused connection as `Other`; only that counts as
## unreachable, so other transport errors are shown as failures.
send! : Transport.Request => Try(Transport.Response, [Unreachable, Failed(Str), Interrupted])
send! = |req| {
	response =
		match Http.send!(to_http(req), {}) {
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
stream! : Transport.Request => Try(Transport.Streamed, [Failed(Str), Interrupted])
stream! = |req| {
	request = to_http(req)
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

to_http = |req|
	match req.method {
		Get => Request.from_method(GET).with_uri(req.url)
		Post =>
			Request.from_method(POST)
				.with_uri(req.url)
				.add_header("Content-Type", "application/json")
				.with_body(Str.to_utf8(req.body))
	}

failure = |req, err| "Could not reach ${req.url}: ${describe(err)}"

broke_off = |req, err| "The answer from ${req.url} broke off: ${describe(err)}"

bad_utf8 = |req| "The answer from ${req.url} is not valid UTF-8."

## Basic-cli reports a refused connection in `Other`, with the OS message.
refused : Str -> Bool
refused = |message| {
	lower = message.with_ascii_lowercased()
	lower.contains("connection refused")
		or lower.contains("actively refused")
		or lower.contains("no connection could be made")
		or lower.contains("os error 10061")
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

expect !refused("the host limited a chunk read")
