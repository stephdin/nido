import pf.Utc

## The real clock for `Session.Deps.now!`. basic-cli knows no local time
## zone, so this is UTC.
Clock :: [].{

	## The current time as ISO 8601, like `2026-12-15T09:30:00Z`.
	now! : () => Str
	now! = || Utc.now!().to_iso_8601()
}
