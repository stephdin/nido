import pf.Path
import ../config/Config

## `nido.conf` in the working directory, created from `Config.template` if missing.
ConfigFile :: [].{
	path : Str
	path = "nido.conf"

	load! : () => Try(Config.Settings, [ConfigUnreadable(Str), ConfigUnwritable(Str), BadConfig([BadLine(U64), UnknownKey(U64, Str), DuplicateKey(U64, Str), MissingKey(Str)])])
	load! = || {
		file = Path.utf8(path)
		text =
			match Path.read_utf8!(file) {
				Ok(content) => content
				Err(PathErr(err, _)) => {
					if err != NotFound {
						return Err(ConfigUnreadable(err.to_str()))
					}
					match Path.write_utf8!(file, Config.template) {
						Ok({}) => Config.template
						Err(PathErr(write_err, _)) => return Err(ConfigUnwritable(write_err.to_str()))
					}
				}
			}
		Config.parse(text)
	}

	## `Session.Ports.save_model!`. Writes only if the value changed.
	save_model! : Str => Try({}, [SaveFailed(Str)])
	save_model! = |id| {
		file = Path.utf8(path)
		text = Path.read_utf8!(file) ?? ""
		updated = Config.with_model(text, id)
		if updated == text {
			return Ok({})
		}
		match Path.write_utf8!(file, updated) {
			Ok({}) => Ok({})
			Err(PathErr(err, _)) => Err(SaveFailed(err.to_str()))
		}
	}
}
