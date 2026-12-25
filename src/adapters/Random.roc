import pf.Random as PlatformRandom
import ../agent/Session

## `Session.Random`, with basic-cli's OS entropy source.
Random :: [].{
	port : Session.Random
	port = { seed_u64!: seed_u64! }
}

seed_u64! : () => Try(U64, [Failed(Str)])
seed_u64! = ||
	match PlatformRandom.seed_u64!() {
		Ok(seed) => Ok(seed)
		Err(RandomErr(err)) => Err(Failed(err.to_str()))
	}
