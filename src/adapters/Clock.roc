import pf.Signal
import pf.Sleep
import pf.Utc
import ../agent/Session

## `Session.Clock`, with basic-cli's Utc and Sleep.
Clock :: [].{
	port : Session.Clock
	port = { now!, ms!, sleep! }
}

## The current time as ISO 8601, like `2026-12-15T09:30:00Z`. basic-cli
## has no local time zone, so this is UTC.
now! : () => Str
now! = || Utc.now!().to_iso_8601()

## Milliseconds since 1970, only for durations. (`Monotonic` hides its value.)
ms! : () => U64
ms! = || Utc.now!().to_millis_since_epoch().to_u64_wrap()

## A Ctrl+C is acknowledged here, like in `HttpTransport`.
sleep! : U64 => Try({}, [Interrupted])
sleep! = |ms|
	match Sleep.millis!(ms) {
		Ok({}) => Ok({})
		Err(Interrupted) => {
			_ = Signal.poll!()
			Err(Interrupted)
		}
	}
