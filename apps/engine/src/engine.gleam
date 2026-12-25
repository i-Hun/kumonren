//// The main process owns the admission gate and outlives the worker tree.

import engine/config
import engine/hub_client
import engine/workers
import ffi
import gleam/erlang/process
import gleam/io
import gleam/otp/actor
import gleam/result
import gleam/string
import logging

const drain_ms = 20_000

/// Why the engine did not start.
type StartFailure {
  InvalidConfig(config.ConfigError)
  GateNotRegistered
  SignalNotTrapped(ffi.SignalFailure)
  WorkersNotStarted(actor.StartError)
}

fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    InvalidConfig(error) -> config.describe(error)
    GateNotRegistered -> "cannot register admission gate"
    SignalNotTrapped(failure) -> ffi.signal_failure_to_string(failure)
    WorkersNotStarted(error) -> string.inspect(error)
  }
}

/// Serves turns until its workers have stopped, after a signal or a defect.
/// Both end with exit status 1.
pub fn main() -> Nil {
  logging.configure()
  case config.load() |> result.map_error(InvalidConfig) |> result.try(serve) {
    Error(failure) ->
      panic as { "engine did not start: " <> start_failure_to_string(failure) }
    Ok(Nil) -> ffi.halt(1)
  }
}

fn serve(config: config.Config) -> Result(Nil, StartFailure) {
  // A name is visible to every worker, including replacements and the linked
  // processes running a step. Closing it needs no worker to read its mailbox.
  let gate = process.new_name("engine_admission")
  use Nil <- result.try(
    process.register(process.self(), gate)
    |> result.replace_error(GateNotRegistered),
  )
  use Nil <- result.try(
    ffi.on_sigterm(fn() {
      // Do not return to the VM's normal (successful) SIGTERM shutdown. The
      // supervisor ends first if all workers drain; otherwise this is the one
      // deadline for the whole tree, including blocked claims and renewals.
      let _ = process.unregister(gate)
      process.sleep(drain_ms)
      ffi.halt(1)
    })
    |> result.map_error(SignalNotTrapped),
  )
  process.trap_exits(True)
  let draining = fn() { process.named(gate) == Error(Nil) }
  let send = hub_client.http(config.hub_url)
  use tree <- result.map(
    workers.start(config, send, draining) |> result.map_error(WorkersNotStarted),
  )
  let reason =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(tree.pid), fn(down) {
      down.reason
    })
    |> process.selector_receive_forever
  io.println("engine stopped: " <> string.inspect(reason))
}
