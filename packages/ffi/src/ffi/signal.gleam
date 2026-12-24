//// Elixir runs traps before the VM's default signal handler.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/result
import gleam/string

pub type Failure {
  NotTrapped(reason: Dynamic)
}

pub fn failure_to_string(failure: Failure) -> String {
  let NotTrapped(reason:) = failure
  string.inspect(reason)
}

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

@external(erlang, "erlang", "halt")
pub fn halt(status: Int) -> Nil
