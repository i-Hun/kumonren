//// What this module needs from the outside: a place that runs sandboxes.
//// Every sandbox has the same approved image, limits and hosts it may reach, set
//// by the operator, so no operation takes them.

import sandbox/domain.{
  type Command, type Denial, type Name, type Output, type State,
}

/// Why the driver did not do a step, or why nobody knows.
pub type DriverError {
  /// No answer, so the outcome is unknown. Everything but `run` may be repeated.
  Unavailable(detail: String)
  /// The sandbox is not ready for commands.
  NotRunning
  /// A defect or a refusal. Repeating will not help.
  Refused(detail: String)
}

/// Whether a running sandbox may reach exactly the hosts of today.
pub type Hosts {
  HostsInForce
  /// The sandbox still has older ones.
  HostsPending
}

/// What runs sandboxes. Its names and commands are checked already.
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
    /// Gives a running sandbox the hosts of today and tells whether they are
    /// in force already. An old sandbox may still have the list of its first start.
    refresh: fn(Name) -> Result(Hosts, DriverError),
    /// The sandboxes whose refused connections `denials` tells. None if a proxy
    /// of its own writes them to its log.
    recorded: fn() -> Result(List(Name), DriverError),
    /// The refused connections of one sandbox since a time, in their order.
    denials: fn(Name, Int) -> Result(List(Denial), DriverError),
    /// Passes a moment between two looks at the state.
    wait: fn() -> Nil,
  )
}
