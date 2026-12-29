import audit
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import pog
import storage
import task_assignments
import tasks
import tasks/database
import tasks/database/sql

pub fn a_repeated_finish_is_repeated_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let claim_no = database.start(store, board, id)
  assert database.finish(store, board, id, claim_no + 1)
    == Error(tasks.StaleClaim)
  assert database.finish(store, board, id, claim_no) == Ok(tasks.Applied)
  assert database.finish(store, board, id, claim_no) == Ok(tasks.Repeated)
  assert tasks.release(store, board_id: board, task_id: id, claim_no:)
    == Error(tasks.StaleClaim)
  assert database.status(store, board, id) == tasks.Done
}

pub fn a_reviewed_task_cannot_skip_review_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.reviewed(store, board)
  let child = database.task(store, board, [id])
  let claim_no = database.start(store, board, id)
  assert database.finish(store, board, id, claim_no) == Ok(tasks.Applied)
  assert database.finish(store, board, id, claim_no) == Ok(tasks.Repeated)
  assert database.status(store, board, id) == tasks.Review
  assert database.status(store, board, child) == tasks.Todo
}

pub fn a_block_keeps_its_reason_and_note_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let claim_no = database.start(store, board, id)
  let block = fn(reason, note) {
    tasks.block(store, board_id: board, task_id: id, claim_no:, reason:, note:)
  }
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Applied)
  assert database.get(store, board, id).block
    == Some(tasks.Block(tasks.NoAccess, "no key", None))
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Repeated)
  assert block(tasks.NeedsInput, "no key") == Error(tasks.StaleClaim)
  assert block(tasks.NoAccess, "other") == Error(tasks.StaleClaim)
  assert database.finish(store, board, id, claim_no) == Error(tasks.StaleClaim)
  // A delayed repeat stays a repeat after the owner moved on.
  assert tasks.unblock(store, board_id: board, task_id: id, claim_no:)
    == Ok(tasks.Applied)
  assert database.get(store, board, id).block == None
  assert block(tasks.NoAccess, "no key") == Ok(tasks.Repeated)
  assert database.status(store, board, id) == tasks.Ready
}

pub fn a_repeated_release_does_not_touch_the_next_attempt_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let claim_no = database.start(store, board, id)
  let release = fn() {
    tasks.release(store, board_id: board, task_id: id, claim_no:)
  }
  assert release() == Ok(tasks.Applied)
  assert release() == Ok(tasks.Repeated)
  assert database.status(store, board, id) == tasks.Ready
  assert database.start(store, board, id) == claim_no + 1
  assert release() == Ok(tasks.Repeated)
  assert database.status(store, board, id) == tasks.Running
}

pub fn two_parents_finishing_at_once_free_their_children_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  use _ <- list.each(list.repeat(Nil, 15))
  let first = database.task(store, board, [])
  let second = database.task(store, board, [])
  let children = [
    database.task(store, board, [first, second]),
    database.task(store, board, [second, first]),
    database.task(store, board, [first, second]),
  ]
  let first_no = database.start(store, board, first)
  let second_no = database.start(store, board, second)
  assert database.at_once([
      fn() { database.finish(store, board, first, first_no) },
      fn() { database.finish(store, board, second, second_no) },
    ])
    == [Ok(tasks.Applied), Ok(tasks.Applied)]
  assert list.map(children, database.status(store, board, _))
    == [tasks.Ready, tasks.Ready, tasks.Ready]
}

pub fn a_finish_frees_only_the_children_that_wait_for_nothing_else_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let parent = database.task(store, board, [])
  let done = database.task(store, board, [])
  database.complete(store, board, done)
  let open = database.task(store, board, [])
  let dropped = database.task(store, board, [])
  let free = database.task(store, board, [parent])
  let after_done = database.task(store, board, [parent, done])
  let after_open = database.task(store, board, [parent, open])
  let after_dropped = database.task(store, board, [parent, dropped])
  let cancelled = database.task(store, board, [parent])
  let grandchild = database.task(store, board, [free])
  let cancel = fn(id) { tasks.cancel(store, board_id: board, task_id: id) }
  assert cancel(dropped) == Ok(tasks.Applied)
  assert cancel(cancelled) == Ok(tasks.Applied)
  database.complete(store, board, parent)
  assert list.map(
      [free, after_done, after_open, after_dropped, cancelled, grandchild],
      database.status(store, board, _),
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
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let parent = database.task(store, board, [])
  let assert Ok(pog.Returned(count: 20_000, ..)) =
    sql.insert_children(database, parent, board, 20_000)
  let claim_no = database.start(store, board, parent)
  assert database.finish(store, board, parent, claim_no) == Ok(tasks.Applied)
  assert database.status(store, board, parent <> "/20000") == tasks.Ready
}

/// What a store that tells has said, in order.
fn heard(said: process.Subject(told)) -> List(told) {
  case process.receive(said, within: 0) {
    Ok(one) -> [one, ..heard(said)]
    Error(Nil) -> []
  }
}

pub fn a_store_that_tells_names_the_card_and_where_it_is_test() -> Nil {
  use database <- database.with_db
  let said = process.new_subject()
  let store =
    tasks.postgres_telling(
      database,
      actor: audit.Engine,
      tell: fn(_, b, t, n, at) {
        process.send(said, #(b, t, n, at))
        Ok(Nil)
      },
    )
  let board = database.fresh("board")
  let plain = database.task(store, board, [])
  let claim_no = database.start(store, board, plain)
  // A release brings the card nowhere that anybody waits for.
  assert tasks.release(store, board_id: board, task_id: plain, claim_no:)
    == Ok(tasks.Applied)
  assert heard(said) == []
  let next = database.start(store, board, plain)
  assert database.finish(store, board, plain, next) == Ok(tasks.Applied)
  // A repeat is not told again.
  assert database.finish(store, board, plain, next) == Ok(tasks.Repeated)
  assert heard(said) == [#(board, plain, next, tasks.ReachedDone)]

  let id = database.reviewed(store, board)
  let first = database.start(store, board, id)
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
  let second = database.start(store, board, id)
  assert database.finish(store, board, id, second) == Ok(tasks.Applied)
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
  use database <- database.with_db
  let store =
    tasks.postgres_telling(
      database,
      actor: audit.Engine,
      tell: fn(_, _, _, _, _) { Error(storage.Unavailable) },
    )
  let board = database.fresh("board")
  let id = database.task(store, board, [])
  let claim_no = database.start(store, board, id)
  assert database.finish(store, board, id, claim_no) == Error(tasks.TryAgain)
  assert database.status(store, board, id) == tasks.Running
  // The attempt is still the live one.
  assert database.finish(tasks.postgres(database), board, id, claim_no)
    == Ok(tasks.Applied)
}

pub fn a_hub_notice_is_told_from_the_same_written_words_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("person/owner")
  let note = "The agent needs input."
  let system = database.task(store, board, [])
  let written = database.task(store, board, [])
  let system_claim = database.start(store, board, system)
  let written_claim = database.start(store, board, written)
  let by_hub = fn() {
    tasks.block_noticed(
      store,
      board,
      system,
      system_claim,
      tasks.NeedsInput,
      note,
      Some(tasks.AgentNeedsInput),
    )
  }
  assert by_hub() == Ok(tasks.Applied)
  assert by_hub() == Ok(tasks.Repeated)
  assert tasks.block(
      store,
      board,
      written,
      written_claim,
      tasks.NeedsInput,
      note,
    )
    == Ok(tasks.Applied)
  let code = fn(id) {
    let assert Some(block) = database.get(store, board, id).block
    let assert Ok([attempt]) = task_assignments.attempts(store, board, id)
    #(block.code, attempt.note, attempt.note_code)
  }
  assert code(system)
    == #(Some("agent_needs_input"), Some(note), Some("agent_needs_input"))
  assert code(written) == #(None, Some(note), None)
  // A later move leaves no code on the card; history keeps it.
  assert tasks.unblock(store, board, system, system_claim) == Ok(tasks.Applied)
  let assert Ok([attempt]) = task_assignments.attempts(store, board, system)
  assert attempt.note_code == Some("agent_needs_input")
}
