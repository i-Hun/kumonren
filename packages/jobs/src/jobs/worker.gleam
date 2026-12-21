//// A supervised process that takes jobs of one queue and runs them one by one.
////
//// Every attempt runs in a process of its own. A crash or a hang ends that
//// attempt and nothing else.

import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import jobs/claim/handler as claiming
import jobs/domain.{type Claim, type Outcome, Retry}
import jobs/finish/handler as finishing
import jobs/ports.{type JobStore}

/// Time to record the outcome before another worker may take the job.
const reserve_ms = 1000

pub type Settings {
  Settings(
    queue: String,
    /// How long one attempt may take. At least two seconds.
    lease_seconds: Int,
    /// Pause after an empty queue or an unavailable database.
    idle_ms: Int,
  )
}

pub opaque type Message {
  Look
}

pub fn supervised(
  store: JobStore,
  settings: Settings,
  run: fn(Claim) -> Outcome,
) -> ChildSpecification(Nil) {
  supervision.worker(fn() { start(store, settings, run) })
}

pub fn start(
  store: JobStore,
  settings: Settings,
  run: fn(Claim) -> Outcome,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(self) {
    case settings.lease_seconds >= 2 && settings.idle_ms > 0 {
      False -> Error("a worker needs a lease of 2 seconds and a pause")
      True -> {
        process.send(self, Look)
        Ok(actor.initialised(self) |> actor.returning(Nil))
      }
    }
  })
  |> actor.on_message(fn(self, _look) {
    look(store, settings, run, self)
    actor.continue(self)
  })
  |> actor.start
}

fn look(
  store: JobStore,
  settings: Settings,
  run: fn(Claim) -> Outcome,
  self: Subject(Message),
) -> Nil {
  let command = claiming.Command(settings.queue, settings.lease_seconds)
  case claiming.handle(store, command) {
    Ok(Some(claim)) -> {
      let limit = settings.lease_seconds * 1000 - reserve_ms
      let outcome = attempt(fn() { run(claim) }, limit)
      // Nothing to do on an error: the lease runs out and the job is free.
      let _ = finishing.handle(store, claim, outcome)
      process.send(self, Look)
    }
    Ok(None) | Error(_) -> {
      process.send_after(self, settings.idle_ms, Look)
      Nil
    }
  }
}

type Report {
  Finished(Outcome)
  Died
}

fn attempt(run: fn() -> Outcome, limit_ms: Int) -> Outcome {
  let answer = process.new_subject()
  let pid = process.spawn_unlinked(fn() { process.send(answer, run()) })
  let monitor = process.monitor(pid)
  let report =
    process.new_selector()
    |> process.select_map(answer, Finished)
    |> process.select_specific_monitor(monitor, fn(_) { Died })
    |> process.selector_receive(within: limit_ms)
  process.demonitor_process(monitor)
  process.kill(pid)
  case report |> result.replace_error(Retry("the attempt took too long")) {
    Ok(Finished(outcome)) -> outcome
    Ok(Died) -> Retry("the attempt crashed")
    Error(outcome) -> outcome
  }
}
