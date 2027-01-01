import audit
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import pog
import sessions
import sessions/lock_holder/sql as locks
import sessions/support
import storage
import turn_progress as progress

const due = progress.Policy(0, 0, 1, 60)

fn check(
  db: pog.Connection,
  id: String,
  number: Int,
) -> Result(Nil, storage.Failure) {
  progress.check(db, id, number, due, fn(_, _) { Ok(progress.Recorded) })
}

pub fn a_second_hub_cannot_repeat_the_warning_or_recovery_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("s")
  let id = support.claimed_turn(turns, messages, session, "task")
  let warn = fn() {
    progress.check(db, id, 1, progress.Policy(0, 60, 1, 60), fn(_, _) {
      Ok(progress.Recorded)
    })
  }
  assert support.at_once(list.repeat(warn, 5)) == list.repeat(Ok(Nil), 5)
  assert sessions.renew_claim(turns, id, 1, 120) == Ok(Nil)
  assert support.at_once(list.repeat(fn() { check(db, id, 1) }, 5))
    == list.repeat(Ok(Nil), 5)
  assert sessions.renew_claim(turns, id, 1, 120) == Error(sessions.ClaimLost)
  let assert Ok(sessions.Claimed(turn_id: taken, claim_number: 2, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("new"),
      60,
      sessions.without_sandboxes,
    )
  assert taken == id
  assert check(db, id, 1) == Ok(Nil)
  assert sessions.renew_claim(turns, id, 2, 120) == Ok(Nil)
  assert check(db, id, 2) == Ok(Nil)
  assert progress.warning(db, id)
    == Ok(Some(progress.Warning("starting", "recovery_limit")))
  // A late generic wake (for instance from a delegated task) cannot unpause it.
  assert storage.transaction(db, fn(_) { sessions.TryAgain }, fn(tx) {
      sessions.wake_turn(tx, session, id)
    })
    == Ok(Nil)
  assert support.state(turns, session) == sessions.Waiting
  assert support.kinds(support.events(db, id))
    == [
      "turn.opened",
      "turn.claimed",
      "turn.stalled",
      "turn.recovering",
      "turn.claimed",
      "turn.paused",
    ]
  assert sessions.stop_turn(turns, session, id) == Ok(sessions.StoppedNow)
  assert progress.warning(db, id) == Ok(None)
}

pub fn a_refused_model_request_is_no_longer_in_progress_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("s")
  let id = support.claimed_turn(turns, messages, session, "task")
  let facts = dict.from_list([#("request_id", audit.Code(id <> "/1"))])
  use kind <- list.each(["usage.sent", "usage.refused"])
  let assert Ok(Nil) =
    storage.transaction(db, fn(failure) { failure }, fn(tx) {
      audit.record(tx, audit.Event(id, kind, facts))
    })
  case kind {
    "usage.sent" -> Nil
    _ -> {
      assert check(db, id, 1) == Ok(Nil)
      assert progress.warning(db, id)
        == Ok(Some(progress.Warning("answer", "no_progress")))
    }
  }
}

fn blocked(
  tx: pog.Connection,
  poll: fn(pog.Connection) -> Result(pog.Returned(row), pog.QueryError),
  message: String,
  left: Int,
) -> row {
  // The holder's cached activity snapshot can miss a new backend.
  let assert Ok(_) = locks.clear_activity_snapshot(tx)
  let assert Ok(waiters) = poll(tx)
  case waiters.rows {
    [] -> {
      assert left > 0 as message
      process.sleep(5)
      blocked(tx, poll, message, left - 1)
    }
    [row, ..] -> row
  }
}

pub fn progress_committing_while_the_inspector_waits_wins_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  let session = support.fresh("s")
  let id = support.claimed_turn(turns, messages, session, "task")
  assert check(db, id, 1) == Ok(Nil)
  let assert Ok(Some(_)) = progress.warning(db, id)
  let done = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(db, fn(failure) { failure }, fn(tx) {
      let assert Ok(_) = locks.hold_session(tx, id)
      process.spawn(fn() {
        progress.check(db, id, 1, progress.Policy(60, 0, 1, 60), fn(_, _) {
          Ok(progress.Recorded)
        })
        |> process.send(done, _)
      })
      let _ = blocked(tx, locks.waiting_on_us, "inspector did not queue", 200)
      let assert Ok(pog.Returned(rows: [_], ..)) = locks.free_turn(tx, id)
      let assert Ok(_) = sessions.lock_claim(tx, session, id, 1)
      progress.advance(tx, id, "model", 60)
    })
  assert process.receive(done, within: 2000) == Ok(Ok(Nil))
  assert check(db, id, 1) == Ok(Nil)
  assert progress.warning(db, id) == Ok(None)
  assert sessions.renew_claim(turns, id, 1, 60) == Ok(Nil)
  assert support.kinds(support.events(db, id))
    == ["turn.opened", "turn.claimed", "turn.stalled", "turn.progressed"]
  assert sessions.complete_turn(turns, id, 1, "answer", "draft")
    == Ok(sessions.Completed)
}

pub fn the_inspector_cannot_undo_stop_completion_or_wait_test() -> Nil {
  use turns, messages, db <- support.with_turns
  support.drain(turns, 1)
  use state <- list.each([
    sessions.Stopping,
    sessions.Done("answer", "draft"),
    sessions.Waiting,
  ])
  let session = support.fresh("s")
  let id = support.claimed_turn(turns, messages, session, "task")
  assert check(db, id, 1) == Ok(Nil)
  let changed = process.new_subject()
  let inspected = process.new_subject()
  let assert Ok(Nil) =
    storage.transaction(db, fn(failure) { failure }, fn(tx) {
      let assert Ok(_) = locks.hold_session(tx, id)
      process.spawn(fn() {
        case state {
          sessions.Stopping -> {
            assert sessions.stop_turn(turns, session, id)
              == Ok(sessions.StopAsked)
          }
          sessions.Waiting -> {
            let assert Ok(_) =
              storage.transaction(db, fn(_) { sessions.TryAgain }, fn(tx) {
                use _ <- result.try(sessions.lock_claim(tx, session, id, 1))
                sessions.wait_claim(tx, id, 1, Some("2099-01-01T00:00:00Z"))
              })
            Nil
          }
          sessions.Running
          | sessions.Stopped
          | sessions.Failed(_)
          | sessions.Done(..) -> {
            let assert Ok(_) =
              sessions.complete_turn(turns, id, 1, "answer", "draft")
            Nil
          }
        }
        process.send(changed, Nil)
      })
      let writer = blocked(tx, locks.waiting_on_us, "writer did not queue", 200)
      process.spawn(fn() { process.send(inspected, check(db, id, 1)) })
      // Queue both FOR UPDATE statements before releasing the session row.
      // A newly arriving inspector could otherwise lock it before the writer wakes.
      let _ =
        blocked(
          tx,
          locks.waiting_behind(_, writer.pid),
          "inspector did not queue after the writer",
          200,
        )
      Ok(Nil)
    })
  assert process.receive(changed, 2000) == Ok(Nil)
  assert process.receive(inspected, 2000) == Ok(Ok(Nil))
  assert progress.warning(db, id) == Ok(None)
  assert support.state(turns, session) == state
}
