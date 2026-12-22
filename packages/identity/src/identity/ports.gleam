//// What this module needs from the outside. A port is a record of functions;
//// tests pass a fake, the application the real clock.

pub type Clock {
  Clock(now: fn() -> Int)
}
