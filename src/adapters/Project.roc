import pf.Env
import pf.Path
import pf.System
import ../agent/Session

## `Session.Project`: the folder nido runs in and the OS, read once at start.
Project :: [].{
	port! : () => Session.Project
	port! = || {
		folder =
			match Env.cwd!() {
				Ok(path) => Path.display(path)
				Err(_) => "."
			}
		os =
			match System.target!().os() {
				Windows(_) => "Windows"
				MacOS(_) => "macOS"
				Linux(_) => "Linux"
			}
		{ folder, os }
	}
}
