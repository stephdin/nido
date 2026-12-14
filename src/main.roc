app [main!] {
	http: "https://github.com/roc-lang/http/releases/download/1.0.0/6ZUwqYhCS8PU9Mo6MF7oV82ET2o7KYb57CLKDq4cq4sS.tar.zst",
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.29.0/9WyaGWRAjfxQYBS6Q1BkXR3F1mauDvLUzQDaQmLVAWWC.tar.zst",
}

import pf.Stderr
import pf.Stdout
import ./cli/Ansi
import ./cli/Config
import ./cli/Files
import ./cli/HttpTransport
import ./cli/Repl
import ./cli/View
import ./llm/Llm
import ./llm/Models

main! = |_args| {
	Stdout.write!(Ansi.clear_screen)?
	session = match start!() {
		Ok(value) => value
		Err(err) => {
			Stderr.line!(View.error(err))?
			return Err(Exit(1))
		}
	}
	Stdout.line!(View.title(session.model))?
	Repl.run!(session)
}

## Read the config, connect the real ports and pick the loaded model.
start! = || {
	config = Config.load!()?
	client = { base_url: config.model_url, send!: HttpTransport.send!, stream!: HttpTransport.stream! }
	models = Llm.list_models!(client)?
	model = Models.first_loaded(models)?
	Ok({ client, model, files: { read_file!: Files.read_file!, list_dir!: Files.list_dir! } })
}
