## What every tool module exports as `tool`, and what the user may allow.
Tool :: [].{

	## A tool as nido offers it. `purpose` and the verbs are for the user:
	## `› read a.roc` before it runs, `› reading a.roc` while it runs unasked.
	## `default` is its permission when `nido.conf` doesn't set one.
	Spec : { name : Str, purpose : Str, verb : Str, doing : Str, default : Permission, definition : Str }

	## Run it unasked, ask first, or not at all.
	Permission : [Allow, Ask, Deny]
}
