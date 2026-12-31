//// What this module needs from the outside: a place that runs sandboxes.
//// Images and limits are those of the operator, who also sets the hosts that
//// any sandbox may reach. An operation can only name the former and narrow the
//// latter.

import gleam/option.{type Option}
import sandbox/domain.{
  type Asked, type Command, type Decision, type Look, type Made, type Name,
  type Output, type State,
}
import sandbox/host_rules.{type Allowed}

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
    create: fn(Name, Allowed, Asked) -> Result(Nil, DriverError),
    start: fn(Name, Asked) -> Result(Nil, DriverError),
    /// Keeps the disk.
    stop: fn(Name) -> Result(Nil, DriverError),
    /// Removes the disk too. Fine if the sandbox is not there.
    remove: fn(Name) -> Result(Nil, DriverError),
    run: fn(Name, Command) -> Result(Output, DriverError),
    /// Gives a running sandbox these hosts and tells whether they are in force
    /// already. An old sandbox may still have the list of an earlier operation.
    refresh: fn(Name, Allowed) -> Result(Hosts, DriverError),
    /// The sandbox that has this address, for a proxy that asks who calls.
    at: fn(String) -> Result(Option(Name), DriverError),
    /// The sandboxes whose connections `decisions` tells. None if a proxy
    /// of its own writes them to its log.
    recorded: fn() -> Result(List(Name), DriverError),
    /// The refused connections of one sandbox since a time, in their order.
    decisions: fn(Name, Int) -> Result(List(Decision), DriverError),
    /// The state and how the instance runs or ended, in safe words, as one
    /// look saw them. It changes nothing.
    diagnose: fn(Name) -> Result(Look, DriverError),
    /// What the sandbox was made with, `None` when the next start makes it anew.
    made: fn(Name) -> Result(Option(Made), DriverError),
    /// Passes a moment between two looks at the state.
    wait: fn() -> Nil,
  )
}
