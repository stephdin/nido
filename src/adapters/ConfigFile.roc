import pf.Path
import ../agent/Tools
import ../config/Config

## `nido.conf` in the working directory.
ConfigFile :: [].{

	## The settings, and whether there is no file yet (`fresh`).
	Loaded : { settings : Config.Settings, fresh : Bool }

	## Without a file, the template's settings and `fresh`: the setup writes the file.
	load! : () => Try(Loaded, [ConfigUnreadable(Str), BadConfig(Config.Error)])
	load! = || {
		match read!() {
			Ok(text) => Ok({ settings: Config.parse(text)?, fresh: False })
			Err(Missing) => Ok({ settings: Config.parse(Config.template)?, fresh: True })
			Err(Unreadable(msg)) => Err(ConfigUnreadable(msg))
		}
	}

	## `Config.Save`: the preferred model, `/provider`'s, `/setup`'s and `/tools`'.
	save : Config.Save
	save = {
		model!: save_model!,
		provider!: save_provider!,
		settings!: save_settings!,
		permissions!: save_permissions!,
	}
}

path : Str
path = "nido.conf"

## `/setup`'s answers. Without a file, starts from the template.
save_settings! : Config.Setup => Try({}, [SaveFailed(Str)])
save_settings! = |answers| {
	text = existing!()?
	write!(Config.with_settings(text, answers))
}

## `/tools`' answers. Without a file, starts from the template.
save_permissions! : Tools.Permissions => Try({}, [SaveFailed(Str)])
save_permissions! = |permissions| {
	text = existing!()?
	write!(Config.with_permissions(text, permissions))
}

## The preferred model. Writes only if the value changed.
save_model! : Str => Try({}, [SaveFailed(Str)])
save_model! = |id| {
	text = existing!()?
	updated = Config.with_model(text, id)
	if updated == text {
		return Ok({})
	}
	write!(updated)
}

## `/provider`'s answers: the config word, the URL and the model. Writes only if
## the file changed.
save_provider! : Config.Chosen => Try({}, [SaveFailed(Str)])
save_provider! = |answers| {
	text = existing!()?
	updated = Config.with_provider(text, answers)
	if updated == text {
		return Ok({})
	}
	write!(updated)
}

## The file's text, or the template when there is no file yet.
existing! : () => Try(Str, [SaveFailed(Str)])
existing! = ||
	match read!() {
		Ok(content) => Ok(content)
		Err(Missing) => Ok(Config.template)
		Err(Unreadable(msg)) => Err(SaveFailed(msg))
	}

read! : () => Try(Str, [Missing, Unreadable(Str)])
read! = ||
	match Path.read_utf8!(Path.utf8(path)) {
		Ok(text) => Ok(text)
		Err(PathErr(err, _)) if err == NotFound => Err(Missing)
		Err(PathErr(err, _)) => Err(Unreadable(err.to_str()))
	}

write! : Str => Try({}, [SaveFailed(Str)])
write! = |text|
	match Path.write_utf8!(Path.utf8(path), text) {
		Ok({}) => Ok({})
		Err(PathErr(err, _)) => Err(SaveFailed(err.to_str()))
	}
