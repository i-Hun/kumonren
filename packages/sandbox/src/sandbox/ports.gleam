//// What this module needs from the outside: a place that runs sandboxes.
//// Every sandbox has the same approved image, limits and closed network, set
//// by the operator, so no operation takes them.

import sandbox/domain.{type Command, type Name, type Output, type State}

pub type DriverError {
  /// No answer, so the outcome is unknown. Everything but `run` may be repeated.
  Unavailable(detail: String)
  /// The sandbox is not ready for commands.
  NotRunning
  /// A defect or a refusal. Repeating will not help.
  Refused(detail: String)
}

pub type Driver {
  Driver(
    state: fn(Name) -> Result(State, DriverError),
    /// Every sandbox that is not stopped, whatever else its state is.
    awake: fn() -> Result(List(Name), DriverError),
    /// Hears that somebody wants the sandbox to run. A driver has nothing to do.
    need: fn(Name) -> Nil,
    /// These four only begin a change; `state` tells when it is done.
    create: fn(Name) -> Result(Nil, DriverError),
    start: fn(Name) -> Result(Nil, DriverError),
    /// Keeps the disk.
    stop: fn(Name) -> Result(Nil, DriverError),
    /// Removes the disk too. Fine if the sandbox is not there.
    remove: fn(Name) -> Result(Nil, DriverError),
    run: fn(Name, Command) -> Result(Output, DriverError),
    /// Passes a moment between two looks at the state.
    wait: fn() -> Nil,
  )
}
