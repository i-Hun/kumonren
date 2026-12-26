//// Fixed claim loops, not supervised turns. Only the hub can reassign work. Of
//// the idle ones only the first in the line asks for it.

import engine/config.{type Config}
import engine/hub_client.{type Send, type Turn}
import engine/idle_workers
import engine/observe.{type Event}
import engine/turn
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process.{type Name}
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import gleam/string

const pause_ms = 1000

/// One worker for each turn that may run at once. The tree ends when all of
/// them have drained.
pub fn start(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  note: fn(Event) -> Nil,
) -> actor.StartResult(supervisor.Supervisor) {
  start_with_line(
    config,
    send,
    draining,
    note,
    process.new_name("engine_idle_workers"),
  )
}

/// `start` with the name of the line of the idle workers.
pub fn start_with_line(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  note: fn(Event) -> Nil,
  line: Name(idle_workers.Message),
) -> actor.StartResult(supervisor.Supervisor) {
  // A crash restarts just this slot with no knowledge of its last claim.
  // A normal return means drained, so the last such return ends the tree.
  let child =
    supervision.worker(fn() {
      let pid =
        process.spawn(fn() { serve(config, send, draining, note, line) })
      Ok(actor.Started(pid:, data: Nil))
    })
    |> supervision.restart(supervision.Transient)
    |> supervision.significant(True)
  // Every idle worker ends with the line: that many restarts at once, and one
  // for the line, are no reason to end the engine with the turns that it runs.
  let tree =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.restart_tolerance(
      intensity: config.concurrency + 1,
      period: 5,
    )
    |> supervisor.auto_shutdown(supervisor.AllSignificant)
    |> supervisor.add(idle_workers.supervised(line))
  list.repeat(child, config.concurrency)
  |> list.fold(tree, supervisor.add)
  |> supervisor.start
}

fn serve(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  note: fn(Event) -> Nil,
  line: Name(idle_workers.Message),
) -> Nil {
  use <- bool.guard(draining(), Nil)
  idle_workers.enter(line)
  case ask(config, send, draining, note, None) {
    // This process ends, which lets the next idle worker see the same.
    None -> Nil
    Some(claimed) -> {
      idle_workers.leave(line)
      note(observe.Began)
      let end =
        turn.run(
          send,
          claimed,
          pause_ms,
          steer_policy: config.steer_policy,
          draining:,
        )
      note(observe.Ended(end))
      io.println("turn " <> claimed.id <> ": " <> string.inspect(end))
      serve(config, send, draining, note, line)
    }
  }
}

/// Asks until the hub gives a turn or the engine drains. The worker keeps its
/// place in the line meanwhile, so an unresolved key stays with the one that
/// sent it.
fn ask(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  note: fn(Event) -> Nil,
  unresolved: Option(String),
) -> Option(Turn) {
  use <- bool.guard(draining(), None)
  let key = option.lazy_unwrap(unresolved, new_key)
  let again = fn(unresolved) {
    process.sleep(pause_ms)
    ask(config, send, draining, note, unresolved)
  }
  case hub_client.claim(send, config.engine_token, key) {
    hub_client.Claimed(claimed) -> {
      note(observe.HubAnswered)
      Some(claimed)
    }
    // An empty retry can overtake the original request at the hub.
    hub_client.NothingToClaim -> {
      note(observe.HubAnswered)
      again(unresolved)
    }
    hub_client.Unknown -> {
      note(observe.ClaimFailed)
      again(Some(key))
    }
    hub_client.ClaimRefused(code:) -> {
      note(observe.ClaimFailed)
      io.println("claim refused: " <> code)
      again(None)
    }
  }
}

fn new_key() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
