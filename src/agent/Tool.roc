## What every tool is and shares: its shape, what the user may allow, and
## the arguments several tools take.
Tool :: [].{

	## A tool as nido offers it. `purpose` and the verbs are for the user:
	## `▸ read a.roc` before it runs, `▸ reading a.roc` while it runs unasked.
	## `default` is its permission when `nido.conf` doesn't set one.
	Spec : {
		name : Str,
		purpose : Str,
		verb : Str,
		doing : Str,
		default : Permission,
		definition : Str,
	}

	## Run it unasked, ask first, or not at all.
	Permission : [Allow, Ask, Deny]

	## A permission as `nido.conf`, the database and `/tools` write it.
	permission_word : Permission -> Str
	permission_word = |permission|
		match permission {
			Allow => "allow"
			Ask => "ask"
			Deny => "deny"
		}

	## Every permission with its word.
	permission_words : List((Str, Permission))
	permission_words = [Allow, Ask, Deny].map(|value| (permission_word(value), value))

	## A text for the model, written one rule per sentence.
	sentences : List(Str) -> Str
	sentences = |rules| Str.join_with(rules, " ")

	## A tool's definition as the JSON the model gets: the description, one rule
	## per sentence, and a record of parameters with the names of the required ones.
	define : Str, List(Str), properties, List(Str) -> Str where [properties.Json.Encodable([])]
	define = |tool_name, rules, properties, required|
		Json.to_str({
			type: "function",
			function: {
				name: tool_name,
				description: sentences(rules),
				parameters: { type: "object", properties, required },
			},
		})

	## A text parameter.
	string : Str -> { type : Str, description : Str }
	string = |description| { type: "string", description }

	## A yes-or-no parameter.
	boolean : Str -> { type : Str, description : Str }
	boolean = |description| { type: "boolean", description }

	## A whole-number parameter.
	integer : Str -> { type : Str, description : Str }
	integer = |description| { type: "integer", description }

	## The path parameter of the file tools.
	file_path : { type : Str, description : Str }
	file_path = string("File path relative to the project root.")

	## A JSON field that may be missing or `null`.
	Optional(a) : Try(Try(a, [Null]), [Missing])

	## A JSON number or a numeric string, as small models may quote numbers.
	IntArg := I64.{
		is_eq : _
		parser_for : encoding -> (state -> ArgParsed(IntArg, state))
			where [
				encoding.parse_i64 : encoding, state -> ArgParsed(I64, state),
				encoding.parse_str : encoding, state -> ArgParsed(Str, state),
			]
		parser_for = |encoding| {
			Encoding : encoding
			|state| {
				match encoding.parse_i64(state) {
					Ok(parsed) => Ok({ value: IntArg.(parsed.value), rest: parsed.rest })
					Err(_) => {
						parsed =
							encoding.parse_str(state) ? |InvalidJson(message)| InvalidJson(message)
						number =
							match I64.from_str(parsed.value.trim()) {
								Ok(value) => Ok(value)
								Err(_) => Err(InvalidJson("Numbers are whole numbers, like 12."))
							}
						Ok({ value: IntArg.(number?), rest: parsed.rest })
					}
				}
			}
		}
	}

	## The number in an `IntArg`.
	int_arg : IntArg -> I64
	int_arg = |IntArg.(n)| n

	## An optional integer argument: missing or `null` is `Err(Unset)`.
	optional_int : Optional(IntArg) -> Try(I64, [Unset])
	optional_int = |field|
		match field {
			Ok(Ok(arg)) => Ok(int_arg(arg))
			_ => Err(Unset)
		}

	## The path in a tool call's arguments.
	path_in : Str -> Try(Str, [InvalidJson(Str)])
	path_in = |arguments| {
		args : PathArgs
		args = Json.parse(arguments)?
		Ok(args.path)
	}

	## The pattern in a search tool's arguments.
	pattern_in : Str -> Try(Str, [InvalidJson(Str)])
	pattern_in = |arguments| {
		args : PatternArgs
		args = Json.parse(arguments)?
		Ok(args.pattern)
	}

	## The from/to paths in a move call's arguments.
	move_in : Str -> Try({ from : Str, to : Str }, [InvalidJson(Str)])
	move_in = |arguments| {
		args : MoveArgs
		args = Json.parse(arguments)?
		Ok({ from: args.from, to: args.to })
	}

}

## What a format's parser returns for one value.
ArgParsed(a, state) : Try({ value : a, rest : state }, [InvalidJson(Str)])

## The `{"path": ...}` argument of the file tools; a missing path decodes as "".
PathArgs := { path : Str ?? "" }.{
	is_eq : _
	parser_for : _
}

## The `{"pattern": ...}` argument of the search tools; a missing pattern decodes as "".
PatternArgs := { pattern : Str ?? "" }.{
	is_eq : _
	parser_for : _
}

## The `{"from": ..., "to": ...}` arguments of `move_path`; missing ones decode as "".
MoveArgs := { from : Str ?? "", to : Str ?? "" }.{
	is_eq : _
	parser_for : _
}

# Tests

expect Tool.permission_words == [("allow", Allow), ("ask", Ask), ("deny", Deny)]

expect Tool.path_in("{\"path\":\"src\"}") == Ok("src")

expect Tool.path_in("{\"file\":\"a.roc\"}") == Ok("")

expect Tool.path_in("not json").is_err()

expect Tool.pattern_in("{\"pattern\":\"foo\"}") == Ok("foo")

expect Tool.move_in("{\"from\":\"a\",\"to\":\"b\"}") == Ok({ from: "a", to: "b" })

expect Tool.move_in("not json").is_err()

expect Tool.define("greet", ["Say hello.", "Once."], { who: Tool.string("A name.") }, ["who"]) == "{\"function\":{\"description\":\"Say hello. Once.\",\"name\":\"greet\",\"parameters\":{\"properties\":{\"who\":{\"description\":\"A name.\",\"type\":\"string\"}},\"required\":[\"who\"],\"type\":\"object\"}},\"type\":\"function\"}"

expect Tool.integer("How many.") == { type: "integer", description: "How many." }

parse_int_args : Str -> Try({ n : Optional(IntArg) }, [InvalidJson(Str)])
parse_int_args = |json| Json.parse(json)

expect parse_int_args("{\"n\":5}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Ok(5))

expect parse_int_args("{\"n\":\"5\"}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Ok(5))

expect parse_int_args("{\"n\":null}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Err(Unset))

expect parse_int_args("{}").map_ok(|args| Tool.optional_int(args.n)) == Ok(Err(Unset))
