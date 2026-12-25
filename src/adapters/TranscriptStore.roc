import pf.Path
import pf.Signal
import pf.Sqlite
import ../agent/Transcript
import ../llm/Chat

## `Transcript.Store`, with basic-cli's Sqlite and `sessions.db` in the project root.
TranscriptStore :: [].{

	## The database file.
	path : Str
	path = "sessions.db"

	## Open the database and return the store. On failure, the store's calls
	## all fail with the reason, and `problem` carries it for one warning at start.
	open! : () => { store : Transcript.Store, problem : Try(Str, [None]) }
	open! = || {
		match open_db!() {
			Ok(db) => { store: store_for(db), problem: Err(None) }
			Err(StoreErr(reason)) => { store: unavailable(reason), problem: Ok(reason) }
		}
	}
}

schema_version : I64
schema_version = 2

schema : Str
schema =
	[
		"CREATE TABLE IF NOT EXISTS sessions (",
		"\tid INTEGER PRIMARY KEY,",
		"\ttitle TEXT NOT NULL,",
		"\tcreated_ms INTEGER NOT NULL,",
		"\tupdated_ms INTEGER NOT NULL,",
		"\tstarted TEXT NOT NULL,",
		"\tmodel TEXT NOT NULL,",
		"\tfolder TEXT NOT NULL,",
		"\tsession_id TEXT NOT NULL,",
		"\tprovider TEXT NOT NULL,",
		"\tpermissions TEXT NOT NULL,",
		"\tallowed TEXT NOT NULL,",
		"\tread TEXT NOT NULL,",
		"\tinstructions TEXT NOT NULL",
		");",
		"CREATE TABLE IF NOT EXISTS messages (",
		"\tsession_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,",
		"\tseq INTEGER NOT NULL,",
		"\tmessage TEXT NOT NULL,",
		"\tPRIMARY KEY (session_id, seq)",
		");",
		"CREATE INDEX IF NOT EXISTS messages_session ON messages (session_id, seq);",
		"PRAGMA user_version = 2;",
	]
		|> Str.join_with("\n")

pragmas : Str
pragmas = "PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;"

## A Ctrl+C is acknowledged here, like in the other adapters.
acknowledge! = || {
	_ = Signal.poll!()
}

open_db! : () => Try(Sqlite.Db, [StoreErr(Str)])
open_db! = || {
	db =
		match Sqlite.open!(Path.utf8(TranscriptStore.path), {}) {
			Ok(opened) => opened
			Err(Interrupted) => {
				acknowledge!()
				return Err(StoreErr("interrupted"))
			}
			Err(SqliteErr(err)) => return Err(StoreErr(err.to_str()))
		}

	version =
		match db.query_one!("PRAGMA user_version", Sqlite.Decoder.i64(0)) {
			Ok(n) => n
			Err(Interrupted) => {
				acknowledge!()
				return Err(StoreErr("interrupted"))
			}
			Err(SqliteErr(err)) => return Err(StoreErr(err.to_str()))
			Err(Closed) => return Err(StoreErr("the database was closed"))
			Err(NoRows) => 0
			Err(TooManyRows) => return Err(StoreErr("user_version returned too many rows"))
			Err(BadRow(_)) => return Err(StoreErr("user_version is not a number"))
		}

	if version > schema_version {
		return Err(
			StoreErr(
				"sessions.db was written by a newer nido (schema ${version.to_str()}).",
			),
		)
	}
	if version < 0 {
		return Err(StoreErr("sessions.db has an invalid schema version."))
	}
	if version != 0 and version < schema_version {
		return Err(StoreErr("sessions.db has an older schema; delete it and restart."))
	}
	if version == 0 {
		script!(db, schema)?
	}
	script!(db, pragmas)?
	Ok(db)
}

## Run a script, turning SQLite failures into `StoreErr`.
script! : Sqlite.Db, Str => Try({}, [StoreErr(Str)])
script! = |db, sql|
	match db.execute_script!(sql) {
		Ok({}) => Ok({})
		Err(Interrupted) => {
			acknowledge!()
			Err(StoreErr("interrupted"))
		}
		Err(SqliteErr(err)) => Err(StoreErr(err.to_str()))
		Err(Closed) => Err(StoreErr("the database was closed"))
	}

## Run one statement, turning SQLite failures into `StoreErr`.
run! : Sqlite.Db, Sqlite.Query => Try({}, [StoreErr(Str)])
run! = |db, query|
	match db.execute!(query) {
		Ok({}) => Ok({})
		Err(Interrupted) => {
			acknowledge!()
			Err(StoreErr("interrupted"))
		}
		Err(SqliteErr(err)) => Err(StoreErr(err.to_str()))
		Err(Closed) => Err(StoreErr("the database was closed"))
	}

## Run a query that must return one row.
one! : Sqlite.Db, Sqlite.Query, Sqlite.Decoder(a, err) => Try(a, [StoreErr(Str)])
one! = |db, query, decoder|
	match db.query_one!(query, decoder) {
		Ok(value) => Ok(value)
		Err(Interrupted) => {
			acknowledge!()
			Err(StoreErr("interrupted"))
		}
		Err(SqliteErr(err)) => Err(StoreErr(err.to_str()))
		Err(Closed) => Err(StoreErr("the database was closed"))
		Err(NoRows) => Err(StoreErr("no row came back"))
		Err(TooManyRows) => Err(StoreErr("more than one row came back"))
		Err(BadRow(_)) => Err(StoreErr("a stored row could not be decoded"))
	}

## Run a query that may return no row; no row is `Missing`.
find! : Sqlite.Db, Sqlite.Query, Sqlite.Decoder(a, err) => Try(a, [StoreErr(Str), Missing])
find! = |db, query, decoder|
	match db.query_one!(query, decoder) {
		Ok(value) => Ok(value)
		Err(Interrupted) => {
			acknowledge!()
			Err(StoreErr("interrupted"))
		}
		Err(SqliteErr(err)) => Err(StoreErr(err.to_str()))
		Err(Closed) => Err(StoreErr("the database was closed"))
		Err(NoRows) => Err(Missing)
		Err(TooManyRows) => Err(StoreErr("more than one row came back"))
		Err(BadRow(_)) => Err(StoreErr("a stored row could not be decoded"))
	}

## Run a query and decode every row.
rows! : Sqlite.Db, Sqlite.Query, Sqlite.Decoder(a, err) => Try(List(a), [StoreErr(Str)])
rows! = |db, query, decoder|
	match db.query_all!(query, decoder) {
		Ok(values) => Ok(values)
		Err(Interrupted) => {
			acknowledge!()
			Err(StoreErr("interrupted"))
		}
		Err(SqliteErr(err)) => Err(StoreErr(err.to_str()))
		Err(Closed) => Err(StoreErr("the database was closed"))
		Err(BadRow(_)) => Err(StoreErr("a stored row could not be decoded"))
	}

SessionRow : {
	id : I64,
	title : Str,
	created_ms : I64,
	updated_ms : I64,
	started : Str,
	model : Str,
	folder : Str,
	session_id : Str,
	provider : Str,
	permissions : Str,
	allowed : Str,
	read : Str,
	instructions : Str,
}

session_decoder : Sqlite.Decoder(SessionRow, Sqlite.DecodeErr)
session_decoder =
	{
		id: Sqlite.Decoder.i64("id"),
		title: Sqlite.Decoder.str("title"),
		created_ms: Sqlite.Decoder.i64("created_ms"),
		updated_ms: Sqlite.Decoder.i64("updated_ms"),
		started: Sqlite.Decoder.str("started"),
		model: Sqlite.Decoder.str("model"),
		folder: Sqlite.Decoder.str("folder"),
		session_id: Sqlite.Decoder.str("session_id"),
		provider: Sqlite.Decoder.str("provider"),
		permissions: Sqlite.Decoder.str("permissions"),
		allowed: Sqlite.Decoder.str("allowed"),
		read: Sqlite.Decoder.str("read"),
		instructions: Sqlite.Decoder.str("instructions"),
	}.Sqlite.Decoder

SummaryRow : {
	id : I64,
	title : Str,
	updated_ms : I64,
	messages : I64,
	model : Str,
}

summary_decoder : Sqlite.Decoder(SummaryRow, Sqlite.DecodeErr)
summary_decoder =
	{
		id: Sqlite.Decoder.i64("id"),
		title: Sqlite.Decoder.str("title"),
		updated_ms: Sqlite.Decoder.i64("updated_ms"),
		messages: Sqlite.Decoder.i64("messages"),
		model: Sqlite.Decoder.str("model"),
	}.Sqlite.Decoder

## `save!` writes the session row and replaces its messages in one transaction.
save! : Sqlite.Db, Transcript.Saved => Try(U64, [StoreErr(Str)])
save! = |db, saved| {
	encoded = Transcript.encode(saved.conversation)
	title = Transcript.title(saved.conversation.messages)
	now = saved.now_ms.to_i64_try() ?? 0
	match db.transaction!(
		|| {
			id =
				match saved.id {
					Ok(existing) => {
						existing_i64 = existing.to_i64_try() ?? 0
						sql =
							Str.join_with(
								[
									"UPDATE sessions SET title = ?, updated_ms = ?, model = ?,",
									"folder = ?, session_id = ?, provider = ?, permissions = ?,",
									"allowed = ?, read = ?, instructions = ? WHERE id = ?",
								],
								" ",
							)
						run!(
							db,
							Sqlite.Query.new(
								sql,
								[
									String(title),
									Integer(now),
									String(encoded.model),
									String(saved.folder),
									String(encoded.session_id),
									String(encoded.provider),
									String(encoded.permissions),
									String(encoded.allowed),
									String(encoded.read),
									String(encoded.instructions),
									Integer(existing_i64),
								],
							),
						)?
						existing
					}
					Err(Unsaved) => {
						sql =
							Str.join_with(
								[
									"INSERT INTO sessions (title, created_ms, updated_ms, started,",
									"model, folder, session_id, provider, permissions, allowed,",
									"read, instructions) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?,",
									"?, ?) RETURNING id",
								],
								" ",
							)
						one!(
							db,
							Sqlite.Query.new(
								sql,
								[
									String(title),
									Integer(now),
									Integer(now),
									String(saved.conversation.started),
									String(encoded.model),
									String(saved.folder),
									String(encoded.session_id),
									String(encoded.provider),
									String(encoded.permissions),
									String(encoded.allowed),
									String(encoded.read),
									String(encoded.instructions),
								],
							),
							Sqlite.Decoder.i64("id"),
						)?.to_u64_try() ?? 0
					}
				}
			id_i64 = id.to_i64_try() ?? 0
			run!(db, "DELETE FROM messages WHERE session_id = ${Integer(id_i64)}")?
			var $seq = 0.U64
			for message in saved.conversation.messages {
				run!(
					db,
					Sqlite.Query.new(
						"INSERT INTO messages (session_id, seq, message) VALUES (?, ?, ?)",
						[
							Integer(id_i64),
							Integer($seq.to_i64_try() ?? 0),
							String(Chat.message_json(message)),
						],
					),
				)?
				$seq = $seq + 1
			}
			Ok(id)
		},
	) {
		Ok(id) => Ok(id)
		Err(Interrupted) => {
			acknowledge!()
			Err(StoreErr("interrupted"))
		}
		Err(SqliteErr(err)) => Err(StoreErr(err.to_str()))
		Err(Closed) => Err(StoreErr("the database was closed"))
		Err(StoreErr(message)) => Err(StoreErr(message))
	}
}

## `load!` reads one session and its messages in order.
load! : Sqlite.Db, U64 => Try(Transcript.Stored, [StoreErr(Str), Missing])
load! = |db, id| {
	sql =
		Str.join_with(
			[
				"SELECT id, title, created_ms, updated_ms, started, model, folder,",
				"session_id, provider, permissions, allowed, read, instructions",
				"FROM sessions WHERE id = ?",
			],
			" ",
		)
	row = find!(
		db,
		Sqlite.Query.new(sql, [Integer(id.to_i64_try() ?? 0)]),
		session_decoder,
	)?
	messages_json = rows!(
		db,
		Sqlite.Query.new(
			"SELECT message FROM messages WHERE session_id = ? ORDER BY seq",
			[Integer(row.id)],
		),
		Sqlite.Decoder.str("message"),
	)?
	var $messages = []
	for text in messages_json {
		message =
			match Chat.parse_message(text) {
				Ok(parsed) => parsed
				Err(InvalidJson(problem)) =>
					return Err(StoreErr("Could not read a stored message: ${problem}"))
				Err(BadMessage(problem)) =>
					return Err(StoreErr("Could not read a stored message: ${problem}"))
			}
		$messages = $messages.append(message)
	}
	conversation =
		match Transcript.decode({
			session_id: row.session_id,
			provider: row.provider,
			model: row.model,
			started: row.started,
			permissions: row.permissions,
			allowed: row.allowed,
			read: row.read,
			instructions: row.instructions,
			messages: $messages,
		}) {
			Ok(decoded) => decoded
			Err(BadData(message)) =>
				return Err(StoreErr("Could not read session ${id.to_str()}: ${message}"))
		}
	Ok({
		id,
		conversation,
		folder: row.folder,
		created_ms: row.created_ms.to_u64_try() ?? 0,
		updated_ms: row.updated_ms.to_u64_try() ?? 0,
	})
}

## `recent!` lists the newest sessions, with their message counts.
recent! : Sqlite.Db, U64 => Try(List(Transcript.Summary), [StoreErr(Str)])
recent! = |db, limit| {
	sql =
		Str.join_with(
			[
				"SELECT s.id AS id, s.title AS title, s.updated_ms AS updated_ms,",
				"s.model AS model, (SELECT COUNT(*) FROM messages m",
				"WHERE m.session_id = s.id) AS messages FROM sessions s",
				"ORDER BY s.updated_ms DESC, s.id DESC LIMIT ?",
			],
			" ",
		)
	rows = rows!(
		db,
		Sqlite.Query.new(sql, [Integer(limit.to_i64_try() ?? 0)]),
		summary_decoder,
	)?
	Ok(
		rows.map(
			|row| {
				id: row.id.to_u64_try() ?? 0,
				title: row.title,
				updated_ms: row.updated_ms.to_u64_try() ?? 0,
				messages: row.messages.to_u64_try() ?? 0,
				model: row.model,
			},
		),
	)
}

## The store backed by an open connection.
store_for : Sqlite.Db -> Transcript.Store
store_for = |db| {
	{
		save!: |saved| save!(db, saved),
		load!: |id| load!(db, id),
		recent!: |limit| recent!(db, limit),
	}
}

## A store whose calls all fail with the same reason.
unavailable : Str -> Transcript.Store
unavailable = |reason| {
	{
		save!: |_| Err(StoreErr(reason)),
		load!: |_| Err(StoreErr(reason)),
		recent!: |_| Err(StoreErr(reason)),
	}
}
