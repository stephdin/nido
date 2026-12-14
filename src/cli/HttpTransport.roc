import pf.Http
import http.Request
import http.Response
import ../llm/Transport

## The real `send!` and `stream!` for `Transport.Client`, using basic-cli's Http.
HttpTransport :: [].{
	send! : Transport.Request => Try(Transport.Response, Str)
	send! = |req| {
		response = Http.send!(to_http(req), {}) ? |err| unreachable(req, err)
		body = Str.from_utf8(Response.body(response)) ? |_| bad_utf8(req)
		Ok({ status: Response.status(response), body })
	}

	## No idle timeout: loading a model or reading a long prompt can take
	## minutes before the first token.
	stream! : Transport.Request => Try(Transport.Streamed, Str)
	stream! = |req| {
		response = Http.send_streaming!(to_http(req), { idle_timeout: NoTimeout }) ? |err| unreachable(req, err)
		status = response.status()
		if status != 200 {
			bytes = response.read_to_end!(NoLimit) ? |err| unreachable(req, err)
			body = Str.from_utf8(bytes) ? |_| bad_utf8(req)
			return Ok(Rejected({ status, body }))
		}
		chunks = response.chunks().map(
			|item|
				item.map_err(
					|err|
						match err {
							Interrupted => Interrupted
							HttpErr(http_err) => Failed("The answer from ${req.url} broke off: ${describe(HttpErr(http_err))}")
						},
				),
		)
		Ok(Streaming(chunks))
	}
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

unreachable = |req, err| "Could not reach ${req.url}: ${describe(err)}"

bad_utf8 = |req| "The answer from ${req.url} is not valid UTF-8."

## Readable text for an HTTP error. `Other` carries a UTF-8 message.
describe = |err|
	match err {
		HttpErr(Other(bytes)) => Str.from_utf8(bytes) ?? "unknown error"
		HttpErr(Timeout) => "timed out"
		_ => Str.inspect(err)
	}
