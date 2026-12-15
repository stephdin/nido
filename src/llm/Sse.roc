## Server-Sent Events as OpenAI-compatible servers send them: `data: <json>`
## lines with a blank line after each, ending with `data: [DONE]`.
Sse :: [].{

	## Add `bytes` to the unfinished `rest` and return the data of each complete
	## line, plus the new rest. Lines are split as bytes and decoded once
	## complete, since a chunk may end inside a UTF-8 character. Other lines
	## (blank, `:` comments, `event:`, `id:`) and `[DONE]` are skipped.
	feed : List(U8), List(U8) -> Try({ events : List(Str), rest : List(U8) }, [BadUtf8])
	feed = |rest, bytes| {
		all = rest.concat(bytes)
		var $events = []
		var $start = 0.U64
		var $i = 0.U64
		while $i < all.len() {
			if all.get($i) == Ok(newline) {
				line = all.drop_first($start).take_first($i - $start)
				match data(line)? {
					Event(text) => {
						$events = $events.append(text)
					}
					Skip => {}
				}
				$start = $i + 1
			}
			$i = $i + 1
		}
		Ok({ events: $events, rest: all.drop_first($start) })
	}
}

newline = 10.U8

## The data of one line without its `\n`, or `Skip`.
data : List(U8) -> Try([Event(Str), Skip], [BadUtf8])
data = |bytes| {
	line = Str.from_utf8(bytes) ? |_| BadUtf8
	text = line.drop_suffix("\r")
	if !text.starts_with("data:") {
		return Ok(Skip)
	}

	payload = text.drop_prefix("data:").drop_prefix(" ")
	if payload == "[DONE]" {
		Ok(Skip)
	} else {
		Ok(Event(payload))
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

# A chunk that ends inside "ü" (0xC3 0xBC).
expect {
	first = Sse.feed([], Str.to_utf8("data: \"").append(0xC3))
	second = Sse.feed(Str.to_utf8("data: \"").append(0xC3), [0xBC].concat(Str.to_utf8("\"\n\n")))
	first == Ok({ events: [], rest: Str.to_utf8("data: \"").append(0xC3) })
		and second == Ok({ events: ["\"ü\""], rest: [] })
}

expect Sse.feed([], [0xFF, newline]) == Err(BadUtf8)
