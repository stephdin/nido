import pf.Utc

## `Session.Ports.now!`. basic-cli has no local time zone, so this is UTC.
Clock :: [].{

	## The current time as ISO 8601, like `2026-12-15T09:30:00Z`.
	now! : () => Str
	now! = || Utc.now!().to_iso_8601()
}
