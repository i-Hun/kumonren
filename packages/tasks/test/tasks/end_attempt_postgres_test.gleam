import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import pog
import storage
import tasks
import tasks/db
import tasks/db/sql

pub fn a_repeated_finish_is_repeated_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.task(store, board, [])
  let claim_no = db.start(store, board, id)
  assert db.finish(store, board, id, claim_no + 1) == Error(tasks.StaleClaim)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Applied)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Repeated)
  assert tasks.release(store, board_id: board, task_id: id, claim_no:)
    == Error(tasks.StaleClaim)
  assert db.status(store, board, id) == tasks.Done
}

pub fn a_reviewed_task_cannot_skip_review_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.reviewed(store, board)
  let child = db.task(store, board, [id])
  let claim_no = db.start(store, board, id)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Applied)
  assert db.finish(store, board, id, claim_no) == Ok(tasks.Repeated)
  assert db.status(store, board, id) == tasks.Review
  assert db.status(store, board, child) == tasks.Todo
}

pub fn a_block_keeps_its_reason_and_note_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.task(store, board, [])
  let claim_no = db.start(store, board, id)
  let block = fn(reason, note) {
    tasks.block(store, board_id: board, task_id: id, claim_no:, reason:, note:)
  }
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Applied)
  assert db.get(store, board, id).block
    == Some(tasks.Block(tasks.NoAccess, "no key"))
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Repeated)
  assert block(tasks.NeedsInput, "no key") == Error(tasks.StaleClaim)
  assert block(tasks.NoAccess, "other") == Error(tasks.StaleClaim)
  assert db.finish(store, board, id, claim_no) == Error(tasks.StaleClaim)
  // A delayed repeat stays a repeat after the owner moved on.
  assert tasks.unblock(store, board_id: board, task_id: id, claim_no:)
    == Ok(tasks.Applied)
  assert db.get(store, board, id).block == None
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Repeated)
  assert db.status(store, board, id) == tasks.Ready
}

pub fn a_repeated_release_does_not_touch_the_next_attempt_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.task(store, board, [])
  let claim_no = db.start(store, board, id)
  let release = fn() {
    tasks.release(store, board_id: board, task_id: id, claim_no:)
  }
  assert release() == Ok(tasks.Applied)
  assert release() == Ok(tasks.Repeated)
  assert db.status(store, board, id) == tasks.Ready
  assert db.start(store, board, id) == claim_no + 1
  assert release() == Ok(tasks.Repeated)
  assert db.status(store, board, id) == tasks.Running
}

pub fn two_parents_finishing_at_once_free_their_children_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  use _ <- list.each(list.repeat(Nil, 15))
  let first = db.task(store, board, [])
  let second = db.task(store, board, [])
  let children = [
    db.task(store, board, [first, second]),
    db.task(store, board, [second, first]),
    db.task(store, board, [first, second]),
  ]
  let first_no = db.start(store, board, first)
  let second_no = db.start(store, board, second)
  assert db.at_once([
      fn() { db.finish(store, board, first, first_no) },
      fn() { db.finish(store, board, second, second_no) },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert list.map(children, db.status(store, board, _))
    == [tasks.Ready, tasks.Ready, tasks.Ready]
}

pub fn a_finish_frees_only_the_children_that_wait_for_nothing_else_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let parent = db.task(store, board, [])
  let done = db.task(store, board, [])
  db.complete(store, board, done)
  let open = db.task(store, board, [])
  let dropped = db.task(store, board, [])
  let free = db.task(store, board, [parent])
  let after_done = db.task(store, board, [parent, done])
  let after_open = db.task(store, board, [parent, open])
  let after_dropped = db.task(store, board, [parent, dropped])
  let cancelled = db.task(store, board, [parent])
  let grandchild = db.task(store, board, [free])
  let cancel = fn(id) { tasks.cancel(store, board_id: board, task_id: id) }
  assert cancel(dropped) == Ok(tasks.Applied)
  assert cancel(cancelled) == Ok(tasks.Applied)
  db.complete(store, board, parent)
  assert list.map(
      [free, after_done, after_open, after_dropped, cancelled, grandchild],
      db.status(store, board, _),
    )
    == [
      tasks.Ready,
      tasks.Ready,
      tasks.Todo,
      tasks.Todo,
      tasks.Cancelled,
      tasks.Todo,
    ]
}

/// One call for each child would not fit in the time of a transaction.
pub fn a_finish_with_very_many_children_is_in_time_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let parent = db.task(store, board, [])
  let assert Ok(pog.Returned(count: 20_000, ..)) =
    sql.insert_children(db, parent, board, 20_000)
  let claim_no = db.start(store, board, parent)
  assert db.finish(store, board, parent, claim_no) == Ok(tasks.Applied)
  assert db.status(store, board, parent <> "/20000") == tasks.Ready
}

/// What a store that tells has said, in order.
fn heard(said: process.Subject(told)) -> List(told) {
  case process.receive(said, within: 0) {
    Ok(one) -> [one, ..heard(said)]
    Error(Nil) -> []
  }
}

pub fn a_store_that_tells_names_the_card_and_where_it_is_test() -> Nil {
  use db <- db.with_db
  let said = process.new_subject()
  let store =
    tasks.postgres_telling(db, actor: audit.Engine, tell: fn(_, b, t, n, at) {
      process.send(said, #(b, t, n, at))
      Ok(Nil)
    })
  let board = db.fresh("board")
  let plain = db.task(store, board, [])
  let claim_no = db.start(store, board, plain)
  // A release brings the card nowhere that anybody waits for.
  assert tasks.release(store, board_id: board, task_id: plain, claim_no:)
    == Ok(tasks.Applied)
  assert heard(said) == []
  let next = db.start(store, board, plain)
  assert db.finish(store, board, plain, next) == Ok(tasks.Applied)
  // A repeat is not told again.
  assert db.finish(store, board, plain, next) == Ok(tasks.Repeated)
  assert heard(said) == [#(board, plain, next, tasks.ReachedDone)]

  let id = db.reviewed(store, board)
  let first = db.start(store, board, id)
  assert tasks.block(
      store,
      board_id: board,
      task_id: id,
      claim_no: first,
      reason: tasks.NeedsInput,
      note: "which one",
    )
    == Ok(tasks.Applied)
  assert tasks.unblock(store, board_id: board, task_id: id, claim_no: first)
    == Ok(tasks.Applied)
  let second = db.start(store, board, id)
  assert db.finish(store, board, id, second) == Ok(tasks.Applied)
  assert tasks.accept(store, board_id: board, task_id: id, claim_no: second)
    == Ok(tasks.Applied)
  assert heard(said)
    == [
      #(board, id, first, tasks.ReachedBlocked),
      #(board, id, second, tasks.ReachedReview),
      #(board, id, second, tasks.ReachedDone),
    ]
}

pub fn a_card_stays_as_it_was_when_telling_fails_test() -> Nil {
  use db <- db.with_db
  let store =
    tasks.postgres_telling(db, actor: audit.Engine, tell: fn(_, _, _, _, _) {
      Error(storage.Unavailable)
    })
  let board = db.fresh("board")
  let id = db.task(store, board, [])
  let claim_no = db.start(store, board, id)
  assert db.finish(store, board, id, claim_no) == Error(tasks.TryAgain)
  assert db.status(store, board, id) == tasks.Running
  // The attempt is still the live one.
  assert db.finish(tasks.postgres(db), board, id, claim_no) == Ok(tasks.Applied)
}
