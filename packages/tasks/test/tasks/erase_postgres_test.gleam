import gleam/list
import gleam/option.{None}
import storage
import task_erasure
import task_threads.{Run}
import tasks
import tasks/database

/// A chat of the person took the card on in between, and a member ran it too.
pub fn only_the_runs_of_the_board_for_this_person_are_listed_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("team")
  let task = database.task(store, board, [])
  let work = fn(worker, starter) {
    let session = database.fresh("session")
    let key = database.fresh("key")
    let assert Ok(lease) =
      tasks.claim(store, board, task, worker, key, 60, None)
    let turn = database.fresh("turn")
    let run = Run(board, task, lease.claim_no, session, turn, starter)
    let assert Ok(True) =
      storage.transaction(db, tasks.failure, task_threads.bind(_, run))
    let assert Ok(_) = tasks.release(store, board, task, lease.claim_no)
    session
  }
  let first = work("agent/ann", "ann")
  let _ = work("session/chat", "ann")
  let again = work("agent/ann/3", "ann")
  let other = work("agent/bob", "bob")
  let assert Ok(found) = task_erasure.own_runs(db, [task], "ann")
  assert list.length(found) == 2
  assert list.contains(found, first) && list.contains(found, again)
  assert task_erasure.own_runs(db, [task], "bob") == Ok([other])
}
