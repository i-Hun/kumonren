//// The main process owns the admission gate and outlives the worker tree.

import engine/config
import engine/hub_client
import engine/observe
import engine/protocol
import engine/signals
import engine/turn_token
import engine/workers
import ffi
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/result
import gleam/string
import logging
import metrics

const drain_ms = 20_000

/// Why the engine did not start.
type StartFailure {
  InvalidConfig(config.ConfigError)
  GateNotRegistered
  SignalNotTrapped(ffi.SignalFailure)
  NotListening(actor.StartError)
  WorkersNotStarted(actor.StartError)
}

fn start_failure_to_string(failure: StartFailure) -> String {
  case failure {
    InvalidConfig(error) -> config.describe(error)
    GateNotRegistered -> "cannot register admission gate"
    SignalNotTrapped(failure) -> ffi.signal_failure_to_string(failure)
    NotListening(error) | WorkersNotStarted(error) -> string.inspect(error)
  }
}

/// Serves turns until its workers have stopped, after a signal or a defect.
/// Both end with exit status 1.
pub fn main() -> Nil {
  logging.configure()
  // Before the settings are read: a mistyped name may be why one is missing.
  list.each(config.warnings(), logging.log(logging.Warning, _))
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
  let proof = turn_token.proof(config.engine_token)
  let send =
    hub_client.http(config.hub_url, fn(call) {
      [protocol.header, ..proof(call)]
    })
    |> protocol.noticing(io.println)
  let wait = signals.http(config.hub_url, config.engine_token)
  let tally = metrics.tally()
  use Nil <- result.try(listen(config, tally, draining))
  use tree <- result.map(
    workers.start(
      config,
      send,
      draining,
      observe.note(tally, _),
      wait: Some(wait),
    )
    |> result.map_error(WorkersNotStarted),
  )
  let reason =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(tree.pid), fn(down) {
      down.reason
    })
    |> process.selector_receive_forever
  io.println("engine stopped: " <> string.inspect(reason))
}

/// The counters of the engine, and the port for probes and the operator.
fn listen(
  config: config.Config,
  tally: metrics.Tally,
  draining: fn() -> Bool,
) -> Result(Nil, StartFailure) {
  let listener = fn(tree) {
    case config.metrics_port {
      Some(port) ->
        supervisor.add(
          tree,
          metrics.listener(
            bind: config.bind,
            port:,
            collect: fn() { observe.families(metrics.read(tally)) },
            ready: fn() { observe.ready(metrics.read(tally), draining()) },
          ),
        )
      None -> tree
    }
  }
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(metrics.supervised(tally))
  |> listener
  |> supervisor.start
  |> result.replace(Nil)
  |> result.map_error(NotListening)
}
