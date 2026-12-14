import pf.Http
import http.Request
import http.Response
import ../llm/Transport

## The real `send!` for `Transport.Client`, using basic-cli's Http.
HttpTransport :: [].{
	send! : Transport.Request => Try(Transport.Response, Str)
	send! = |req| {
		request =
			match req.method {
				Get => Request.from_method(GET).with_uri(req.url)
				Post =>
					Request.from_method(POST)
						.with_uri(req.url)
						.add_header("Content-Type", "application/json")
						.with_body(Str.to_utf8(req.body))
			}
		response = Http.send!(request, {}) ? |err| "Could not reach ${req.url}: ${describe(err)}"
		body = Str.from_utf8(Response.body(response)) ? |_| "The answer from ${req.url} is not valid UTF-8."
		Ok({ status: Response.status(response), body })
	}
}

## Readable text for an HTTP error. `Other` carries a UTF-8 message.
describe = |err|
	match err {
		HttpErr(Other(bytes)) => Str.from_utf8(bytes) ?? "unknown error"
		HttpErr(Timeout) => "timed out"
		_ => Str.inspect(err)
	}
