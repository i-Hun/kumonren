//// Elixir runs traps before the VM's default signal handler.

import exception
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

/// Scope the traps to one interactive client, restoring the VM on return.
pub fn with_terminal_interrupts(
  handle: fn() -> Nil,
  run: fn() -> a,
) -> Result(a, Failure) {
  // The raw terminal delivers Ctrl+C as input. OTP does not trap SIGINT here.
  let signals = ["sigterm", "sighup", "sigquit"]
  with_traps(
    signals,
    fn() {
      handle()
      atom.create("ok")
    },
    run,
  )
}

fn with_traps(
  signals: List(String),
  handle: fn() -> Atom,
  run: fn() -> a,
) -> Result(a, Failure) {
  case signals {
    [] -> Ok(run())
    [name, ..rest] -> {
      let signal = atom.create(name)
      use id <- result.try(
        trap_signal(signal, handle) |> result.map_error(NotTrapped),
      )
      use <- exception.defer(fn() { untrap_signal(signal, id) })
      with_traps(rest, handle, run)
    }
  }
}

@external(erlang, "Elixir.System", "untrap_signal")
fn untrap_signal(signal: Atom, id: Dynamic) -> Atom

@external(erlang, "Elixir.System", "trap_signal")
fn trap_signal(signal: Atom, handle: fn() -> Atom) -> Result(Dynamic, Dynamic)

/// Ends the whole VM at once, with this exit code.
@external(erlang, "erlang", "halt")
pub fn halt(status: Int) -> Nil
