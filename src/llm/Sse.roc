## Server-Sent Events as OpenAI-compatible servers send them: `data:` lines,
## joined with `\n` into an event that ends with a blank line, and `data: [DONE]`.
Sse :: [].{

	## Add `bytes` to the unfinished event in `rest`: the events it completes, and
	## the bytes of the next event. Split as bytes, since a chunk may end inside a
	## UTF-8 character.
	feed : List(U8), List(U8) -> Try({ events : List(Str), rest : List(U8) }, [BadUtf8])
	feed = |rest, bytes| parse(rest.concat(bytes), False)

	## The events left when the stream ends without a final blank line.
	finish : List(U8) -> Try(List(Str), [BadUtf8])
	finish = |rest| parse(rest, True).map_ok(|result| result.events)
}

newline = 10.U8

## Complete events in `all`, or with `end` the unfinished one too. The rest
## starts at the first byte of the event not yet ended by a blank line.
parse : List(U8), Bool -> Try({ events : List(Str), rest : List(U8) }, [BadUtf8])
parse = |all, end| {
	var $events = []
	var $data = []
	var $start = 0.U64
	var $line_start = 0.U64
	var $i = 0.U64
	while $i < all.len() {
		if all.get($i) == Ok(newline) {
			line = all.drop_first($line_start).take_first($i - $line_start)
			match kind(line)? {
				Data(text) => {
					$data = $data.append(text)
				}
				Blank => {
					if !$data.is_empty() {
						$events = $events.append(Str.join_with($data, "\n"))
						$data = []
					}
					$start = $i + 1
				}
				Skip => {}
			}
			$line_start = $i + 1
		}
		$i = $i + 1
	}

	if end {
		if $line_start < all.len() {
			match kind(all.drop_first($line_start))? {
				Data(text) => {
					$data = $data.append(text)
				}
				Blank => {}
				Skip => {}
			}
		}
		if !$data.is_empty() {
			$events = $events.append(Str.join_with($data, "\n"))
		}
		Ok({ events: $events, rest: [] })
	} else {
		Ok({ events: $events, rest: all.drop_first($start) })
	}
}

## One line without its `\n`: its `data`, the blank line that ends the event, or
## `Skip`.
kind : List(U8) -> Try([Data(Str), Blank, Skip], [BadUtf8])
kind = |bytes| {
	line = Str.from_utf8(bytes) ? |_| BadUtf8
	text = line.drop_suffix("\r")
	if text.is_empty() {
		return Ok(Blank)
	}
	if !text.starts_with("data:") {
		return Ok(Skip)
	}

	payload = text.drop_prefix("data:").drop_prefix(" ")
	if payload == "[DONE]" {
		Ok(Skip)
	} else {
		Ok(Data(payload))
	}
}

# Tests

feed_str = |rest, text| Sse.feed(Str.to_utf8(rest), Str.to_utf8(text))

expect feed_str("", "data: {\"a\":1}\n\n") == Ok({ events: ["{\"a\":1}"], rest: [] })

expect feed_str("", "data: 1\n\ndata: 2\n\ndata: [DONE]\n\n") == Ok({ events: ["1", "2"], rest: [] })

# An event split over two chunks.
expect feed_str("", "data: {\"a\"") == Ok({ events: [], rest: Str.to_utf8("data: {\"a\"") })

expect feed_str("data: {\"a\"", ":1}\n\n") == Ok({ events: ["{\"a\":1}"], rest: [] })

# The rest starts after the last complete line.
expect feed_str("", "data: 1\n\ndata: 2") == Ok({ events: ["1"], rest: Str.to_utf8("data: 2") })

expect feed_str("", "data:1\r\n\r\n") == Ok({ events: ["1"], rest: [] })

expect feed_str("", ": ping\nevent: message\nid: 7\n\n") == Ok({ events: [], rest: [] })

# Multi-line data joins with a newline; the event ends at a blank line.
expect feed_str("", "data: a\ndata: b\n\n") == Ok({ events: ["a\nb"], rest: [] })

# A data line without its blank line waits in rest.
expect feed_str("", "data: 1\n") == Ok({ events: [], rest: Str.to_utf8("data: 1\n") })

expect feed_str("data: 1\n", "\n") == Ok({ events: ["1"], rest: [] })

# A chunk that ends inside "ü" (0xC3 0xBC).
expect {
	first = Sse.feed([], Str.to_utf8("data: \"").append(0xC3))
	second = Sse.feed(Str.to_utf8("data: \"").append(0xC3), [0xBC].concat(Str.to_utf8("\"\n\n")))
	first == Ok({ events: [], rest: Str.to_utf8("data: \"").append(0xC3) })
		and second == Ok({ events: ["\"ü\""], rest: [] })
}

expect Sse.feed([], [0xFF, newline]) == Err(BadUtf8)

# The stream ended without a final blank line or newline.
expect Sse.finish(Str.to_utf8("data: 2")) == Ok(["2"])

expect Sse.finish(Str.to_utf8("data: a\ndata: b\n")) == Ok(["a\nb"])

expect Sse.finish([]) == Ok([])
