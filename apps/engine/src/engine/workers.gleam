//// Fixed claim loops, not supervised turns. Only the hub can reassign work. Of
//// the idle ones only the first in the line asks for it.

import engine/config.{type Config}
import engine/hub_client.{type Send, type Turn}
import engine/idle_workers
import engine/observe.{type Event}
import engine/signals
import engine/turn
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process.{type Name, type Subject}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import gleam/string

const pause_ms = 1000

const idle_ms = 5000

type Worker {
  Worker(
    config: Config,
    send: Send,
    draining: fn() -> Bool,
    note: fn(Event) -> Nil,
    line: Name(idle_workers.Message),
    wake: Subject(Nil),
    renewer: Name(Nil),
  )
}

/// One worker for each turn that may run at once. The tree ends when all of
/// them have drained.
pub fn start(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  note: fn(Event) -> Nil,
  wait wait: Option(signals.Wait),
) -> actor.StartResult(supervisor.Supervisor) {
  start_with_line(
    config,
    send,
    draining,
    note,
    process.new_name("engine_idle_workers"),
    wait:,
  )
}

/// `start` with the name of the line of the idle workers.
pub fn start_with_line(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  note: fn(Event) -> Nil,
  line: Name(idle_workers.Message),
  wait wait: Option(signals.Wait),
) -> actor.StartResult(supervisor.Supervisor) {
  // A crash restarts just this slot with no knowledge of its last claim.
  // A normal return means drained, so the last such return ends the tree.
  let child = fn(renewer) {
    supervision.worker(fn() {
      let pid =
        process.spawn(fn() {
          let wake = process.new_subject()
          serve(Worker(config, send, draining, note, line, wake, renewer))
        })
      Ok(actor.Started(pid:, data: Nil))
    })
    |> supervision.restart(supervision.Transient)
    |> supervision.significant(True)
  }
  // Names belong to the fixed slots, not to turns or restarted processes.
  let renewers =
    int.range(0, config.concurrency, [], fn(names, _) {
      [process.new_name("engine_renewer"), ..names]
    })
  // Every idle worker ends with the line: that many restarts at once, and one
  // for the line, are no reason to end the engine with the turns that it runs.
  let tree =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.restart_tolerance(
      intensity: config.concurrency + 1,
      period: 5,
    )
    |> supervisor.auto_shutdown(supervisor.AllSignificant)
    |> supervisor.add(idle_workers.supervised(line, config.concurrency))
  let tree = case wait {
    Some(wait) -> supervisor.add(tree, signals.supervised(wait, line, renewers))
    None -> tree
  }
  list.fold(renewers, tree, fn(tree, name) { supervisor.add(tree, child(name)) })
  |> supervisor.start
}

fn serve(worker: Worker) -> Nil {
  use <- bool.guard(worker.draining(), Nil)
  idle_workers.enter(worker.line, worker.wake)
  case ask(worker, None) {
    // This process ends, which lets the next idle worker see the same.
    None -> Nil
    Some(claimed) -> {
      idle_workers.leave(worker.line)
      worker.note(observe.Began)
      let end =
        turn.run(
          worker.send,
          claimed,
          pause_ms,
          steer_policy: worker.config.steer_policy,
          draining: worker.draining,
          launcher_wait_ms: worker.config.launcher_wait_seconds * 1000,
          stops: Some(worker.renewer),
        )
      worker.note(observe.Ended(end))
      io.println("turn " <> claimed.id <> ": " <> string.inspect(end))
      serve(worker)
    }
  }
}

/// Asks until the hub gives a turn or the engine drains. The worker keeps its
/// place in the line meanwhile, so an unresolved key stays with the one that
/// sent it.
fn ask(worker: Worker, unresolved: Option(String)) -> Option(Turn) {
  use <- bool.guard(worker.draining(), None)
  let key = option.lazy_unwrap(unresolved, new_key)
  // This attempt covers all earlier hints. A wake during the request must
  // survive until its answer: a 204 may have been decided before that wake.
  clear(worker.wake)
  let people_only = idle_workers.few_are_left(worker.line)
  let token = worker.config.engine_token
  case hub_client.claim(worker.send, token, key, people_only) {
    hub_client.Claimed(claimed) -> {
      worker.note(observe.HubAnswered)
      Some(claimed)
    }
    // An empty retry can overtake the original request at the hub.
    hub_client.NothingToClaim -> {
      worker.note(observe.HubAnswered)
      case unresolved {
        None -> pause(worker, idle_ms)
        Some(_) -> pause(worker, pause_ms)
      }
      ask(worker, unresolved)
    }
    hub_client.Unknown -> {
      worker.note(observe.ClaimFailed)
      process.sleep(pause_ms)
      ask(worker, Some(key))
    }
    hub_client.ClaimRefused(code:) -> {
      worker.note(observe.ClaimFailed)
      io.println("claim refused: " <> code)
      process.sleep(pause_ms)
      ask(worker, None)
    }
  }
}

fn clear(wake: Subject(Nil)) -> Nil {
  case process.receive(wake, within: 0) {
    Ok(Nil) -> clear(wake)
    Error(Nil) -> Nil
  }
}

// Check the admission gate as often as before, even on a long idle wait.
fn pause(worker: Worker, remaining: Int) -> Nil {
  use <- bool.guard(remaining <= 0 || worker.draining(), Nil)
  case process.receive(worker.wake, within: pause_ms) {
    Ok(Nil) -> Nil
    Error(Nil) -> pause(worker, remaining - pause_ms)
  }
}

fn new_key() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
