//// Elixir runs traps before the VM's default signal handler.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/result
import gleam/string

/// Why a signal is not trapped.
pub type Failure {
  NotTrapped(reason: Dynamic)
}

/// The reason as Elixir gave it.
pub fn failure_to_string(failure: Failure) -> String {
  let NotTrapped(reason:) = failure
  string.inspect(reason)
}

/// Runs `handle` when the VM is asked to stop, before it shuts down. The VM
/// waits until `handle` returns.
pub fn on_sigterm(handle: fn() -> Nil) -> Result(Nil, Failure) {
  trap_signal(atom.create("sigterm"), fn() {
    handle()
    atom.create("ok")
  })
  |> result.replace(Nil)
  |> result.map_error(NotTrapped)
}

@external(erlang, "Elixir.System", "trap_signal")
fn trap_signal(signal: Atom, handle: fn() -> Atom) -> Result(Dynamic, Dynamic)

/// Ends the whole VM at once, with this exit code.
@external(erlang, "erlang", "halt")
pub fn halt(status: Int) -> Nil
