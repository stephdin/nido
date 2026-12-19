import pf.Path
import ../agent/Session
import ../config/Config

## `nido.conf` in the working directory.
ConfigFile :: [].{
	path : Str
	path = "nido.conf"

	## Without a file, the template's settings and `fresh`: the setup writes the file.
	load! : () => Try({ settings : Config.Settings, fresh : Bool }, [ConfigUnreadable(Str), BadConfig([BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str), BadValue(U64, Str, List(Str))])])
	load! = || {
		match read!() {
			Ok(text) => Ok({ settings: Config.parse(text)?, fresh: False })
			Err(Missing) => Ok({ settings: Config.parse(Config.template)?, fresh: True })
			Err(Unreadable(msg)) => Err(ConfigUnreadable(msg))
		}
	}

	## `Session.Ports.save_settings!`. Without a file, starts from the template.
	save_settings! : Session.Settings => Try({}, [SaveFailed(Str)])
	save_settings! = |answers| {
		text =
			match read!() {
				Ok(content) => content
				Err(Missing) => Config.template
				Err(Unreadable(msg)) => return Err(SaveFailed(msg))
			}
		write!(Config.with_settings(text, answers))
	}

	## `Session.Ports.save_permissions!`. Without a file, starts from the template.
	save_permissions! : Session.Permissions => Try({}, [SaveFailed(Str)])
	save_permissions! = |permissions| {
		text =
			match read!() {
				Ok(content) => content
				Err(Missing) => Config.template
				Err(Unreadable(msg)) => return Err(SaveFailed(msg))
			}
		write!(Config.with_permissions(text, permissions))
	}

	## `Session.Ports.save_model!`. Writes only if the value changed.
	save_model! : Str => Try({}, [SaveFailed(Str)])
	save_model! = |id| {
		text = read!() ?? ""
		updated = Config.with_model(text, id)
		if updated == text {
			return Ok({})
		}
		write!(updated)
	}
}

read! : () => Try(Str, [Missing, Unreadable(Str)])
read! = ||
	match Path.read_utf8!(Path.utf8(ConfigFile.path)) {
		Ok(text) => Ok(text)
		Err(PathErr(err, _)) if err == NotFound => Err(Missing)
		Err(PathErr(err, _)) => Err(Unreadable(err.to_str()))
	}

write! : Str => Try({}, [SaveFailed(Str)])
write! = |text|
	match Path.write_utf8!(Path.utf8(ConfigFile.path), text) {
		Ok({}) => Ok({})
		Err(PathErr(err, _)) => Err(SaveFailed(err.to_str()))
	}
