## `Json.parse` rejects an explicit `null` (roc-lang/roc#13616), but handles a
## missing field fine (defaults apply). So drop `"key": null` pairs first.
Nulls :: [].{

	## Remove every object field whose value is `null`. Text inside strings and
	## `null` inside arrays stay as they are.
	drop_fields : Str -> Str
	drop_fields = |json| {
		bytes = Str.to_utf8(json)
		var $out = []
		var $i = 0.U64
		var $in_string = False
		var $escaped = False
		var $key_start = 0.U64
		var $skip_comma = False
		while $i < bytes.len() {
			byte = bytes.get($i) ?? 0
			if $in_string {
				$out = $out.append(byte)
				if $escaped {
					$escaped = False
				} else if byte == backslash {
					$escaped = True
				} else if byte == quote {
					$in_string = False
				}
				$i = $i + 1
			} else if $skip_comma and is_space(byte) {
				$i = $i + 1
			} else if $skip_comma and byte == comma {
				$skip_comma = False
				$i = $i + 1
			} else if byte == colon and is_null_at(bytes, skip_spaces(bytes, $i + 1)) {
				# Drop the key, then one comma: the one before it, or else the one after it.
				kept = trim_end_spaces($out.take_first($key_start))
				if kept.last() == Ok(comma) {
					$out = kept.drop_last(1)
				} else {
					$out = kept
					$skip_comma = True
				}
				$i = skip_spaces(bytes, $i + 1) + 4
			} else {
				if byte == quote {
					$key_start = $out.len()
					$in_string = True
				}
				if !is_space(byte) {
					$skip_comma = False
				}
				$out = $out.append(byte)
				$i = $i + 1
			}
		}
		Str.from_utf8($out) ?? json
	}
}

quote = 34.U8

backslash = 92.U8

colon = 58.U8

comma = 44.U8

is_space : U8 -> Bool
is_space = |b| b == 32 or b == 10 or b == 13 or b == 9

skip_spaces : List(U8), U64 -> U64
skip_spaces = |bytes, start| {
	var $i = start
	while $i < bytes.len() and is_space(bytes.get($i) ?? 0) {
		$i = $i + 1
	}
	$i
}

## `null` starts at index `i`.
is_null_at : List(U8), U64 -> Bool
is_null_at = |bytes, i| bytes.drop_first(i).take_first(4) == [110, 117, 108, 108]

trim_end_spaces : List(U8) -> List(U8)
trim_end_spaces = |bytes| {
	var $out = bytes
	while is_space($out.last() ?? 0) {
		$out = $out.drop_last(1)
	}
	$out
}

expect Nulls.drop_fields("{\"a\":null,\"b\":1}") == "{\"b\":1}"

expect Nulls.drop_fields("{\"b\":1,\"a\":null}") == "{\"b\":1}"

expect Nulls.drop_fields("{\"b\":1,\"a\":null,\"c\":2}") == "{\"b\":1,\"c\":2}"

expect Nulls.drop_fields("{\"a\":null}") == "{}"

expect Nulls.drop_fields("{ \"a\" : null , \"b\" : 1 }") == "{ \"b\" : 1 }"

expect Nulls.drop_fields("{\"m\":{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[]}}") == "{\"m\":{\"role\":\"assistant\",\"tool_calls\":[]}}"

# Strings that look like null fields stay untouched, also with escaped quotes.
expect Nulls.drop_fields("{\"a\":\"x\\\":null\",\"b\":\"null\"}") == "{\"a\":\"x\\\":null\",\"b\":\"null\"}"

# Arrays keep their nulls; only object fields are dropped.
expect Nulls.drop_fields("{\"a\":[null,1]}") == "{\"a\":[null,1]}"

expect Nulls.drop_fields("{\"b\":1}") == "{\"b\":1}"
