//// What this module needs from the outside: a place that runs containers.

import sandbox/domain.{type Name, type Specification, type State}

pub type DriverError {
  /// Docker or Kubernetes does not answer. The outcome is unknown, and every
  /// operation may be repeated.
  DriverUnavailable
  /// The approved image is not on this computer.
  ImageMissing
  /// Started, but not ready in time.
  NotReady
  /// A defect or a refusal. Repeating will not help.
  DriverRefused(detail: String)
}

pub type Driver {
  Driver(
    /// Makes the sandbox run as specified and returns its address. A sandbox
    /// that already runs like that is left alone.
    ensure: fn(Specification) -> Result(String, DriverError),
    /// Removes the sandbox and keeps its disk. Fine if it is not there.
    remove: fn(Name) -> Result(Nil, DriverError),
    state: fn(Name) -> Result(State, DriverError),
  )
}
