import pf.Env as PlatformEnv
import pf.OsStr
import pf.Path
import ../config/Env as ConfigEnv

## The process environment and `.env` as one map; `.env` is read and saved here.
EnvFile :: [].{

	## Process environment over `.env`; a missing `.env` is empty.
	load! : () => Try(ConfigEnv.Map, [EnvUnreadable(Str), BadEnv(ConfigEnv.Error)])
	load! = || {
		dotenv =
			match Path.read_utf8!(Path.utf8(path)) {
				Ok(text) => ConfigEnv.parse(text)?
				Err(PathErr(err, _)) if err == NotFound => []
				Err(PathErr(err, _)) => return Err(EnvUnreadable(err.to_str()))
			}
		Ok(ConfigEnv.with_process(dotenv, process_pairs!()))
	}

	## Writes one variable to `.env`, preserving its other lines, and returns
	## the loaded map with it set.
	save : ConfigEnv.Save
	save = { set!: set! }

	set! : Str, Str => Try(ConfigEnv.Map, [EnvSaveFailed(Str)])
	set! = |name, value| {
		text =
			match Path.read_utf8!(Path.utf8(path)) {
				Ok(content) => content
				Err(PathErr(err, _)) if err == NotFound => ""
				Err(PathErr(err, _)) => return Err(EnvSaveFailed(err.to_str()))
			}
		updated = ConfigEnv.set(text, name, value)
		match Path.write_utf8!(Path.utf8(path), updated) {
			Ok({}) => {
				parsed =
					match ConfigEnv.parse(updated) {
						Ok(map) => map
						Err(_) => return Err(EnvSaveFailed("The saved .env could not be read."))
					}
				Ok(ConfigEnv.with_process(parsed, process_pairs!()))
			}
			Err(PathErr(err, _)) => Err(EnvSaveFailed(err.to_str()))
		}
	}
}

path : Str
path = ".env"

## The process environment as UTF-8 names and values, skipping non-Unicode entries.
process_pairs! : () => List((Str, Str))
process_pairs! = ||
	PlatformEnv.dict!()
		.keep_if(|(name, value)| name.to_str_try().is_ok() and value.to_str_try().is_ok())
		.map(|(name, value)| (name.to_str_try() ?? "", value.to_str_try() ?? ""))
