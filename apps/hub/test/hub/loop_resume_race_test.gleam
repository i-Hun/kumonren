import exception
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import hub/sql
import hub/support
import pog
import storage
import trigger_loops
import triggers

// Start at the first positive epoch second so firing cannot pick up schedules
// left by other tests.
const first = 1

const interval = 30

fn resume_during_resolution(
  outcome: trigger_loops.ResultOfTick,
) -> triggers.Trigger {
  use database <- support.with_database
  use other <- support.with_database
  let person = support.fresh("loop-resume-person")
  let id = support.fresh("loop-resume")
  let session_id = support.fresh("loop-resume-session")
  let assert Ok(True) =
    trigger_loops.create(
      database,
      id:,
      person_id: person,
      name: "Watch order",
      prompt: "Check status",
      conversation: session_id,
      session_id:,
      settings: trigger_loops.Settings(3, 1000, interval, interval, None),
      now: first - 1,
    )
  use <- exception.defer(fn() {
    let assert Ok(True) = triggers.remove(database, person, id)
  })
  let assert Ok(_) = triggers.fire(database, now: first)
  let assert Ok(True) = {
    use tx <- storage.transaction(database, fn(error) { error })
    trigger_loops.admit(tx, id, first, session_id, 1, replay: False)
  }
  let assert Ok(pending) = trigger_loops.pending(database)
  let assert Ok(tick) = list.find(pending, fn(tick) { tick.trigger_id == id })
  let assert Ok(True) = triggers.pause(database, person, id)

  let done = process.new_subject()
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, fn(error) { error })
    // The next deadline is written but not visible to the other connection.
    let assert Ok(Nil) = trigger_loops.resolve(tx, tick, outcome, now: first)
    process.spawn(fn() {
      process.send(done, triggers.resume(other, person, id, now: first + 1))
    })
    await_resume(tx, done, 200)
    Ok(Nil)
  }
  assert process.receive(done, within: 3000) == Ok(Ok(Nil))
  let assert Ok([stored]) = triggers.of_person(database, person)
  stored
}

fn await_resume(
  tx: pog.Connection,
  done: process.Subject(Result(Nil, triggers.NotResumed)),
  attempts: Int,
) -> Nil {
  let assert True = attempts > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> Nil
    [] -> {
      let assert Error(Nil) = process.receive(done, within: 10)
      await_resume(tx, done, attempts - 1)
    }
  }
}

pub fn resume_keeps_the_resolved_deadline_test() -> Nil {
  let stored = resume_during_resolution(trigger_loops.Answered("digest"))
  assert stored.next_at == Some(first + interval)
  assert !stored.paused
}

pub fn resume_does_not_reopen_a_newly_terminal_loop_test() -> Nil {
  let stored = resume_during_resolution(trigger_loops.Ended("condition_met"))
  assert stored.next_at == None
  assert stored.loop_status == Some("condition_met")
  assert stored.paused
}
