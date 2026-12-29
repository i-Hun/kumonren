import gleam/option.{None, Some}
import pog
import task_assignments.{Accepted, Attempted, SentBack}
import task_goals
import task_outcomes.{Completion, Cycle}
import tasks
import tasks/database
import tasks/database/sql

fn completed_at(connection: pog.Connection, task: String) -> String {
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.completion(connection, task)
  row.completed_at
}

pub fn a_direct_finish_dates_the_completion_once_test() -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let board = database.fresh("board")
  let task = database.task(store, board, [])
  let claim = database.start(store, board, task)
  assert completed_at(connection, task) == ""
  assert database.finish(store, board, task, claim) == Ok(tasks.Applied)
  let done = completed_at(connection, task)
  assert done != ""
  assert database.finish(store, board, task, claim) == Ok(tasks.Repeated)
  assert completed_at(connection, task) == done
}

pub fn review_waits_for_acceptance_to_date_the_completion_test() -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let board = database.fresh("board")
  let task = database.reviewed(store, board)
  let claim = database.start(store, board, task)
  assert database.finish(store, board, task, claim) == Ok(tasks.Applied)
  assert completed_at(connection, task) == ""
  let accept = fn() {
    tasks.accept(store, board_id: board, task_id: task, claim_no: claim)
  }
  assert accept() == Ok(tasks.Applied)
  let done = completed_at(connection, task)
  assert done != ""
  assert accept() == Ok(tasks.Repeated)
  assert completed_at(connection, task) == done
}

fn date_task(
  connection: pog.Connection,
  task: String,
  created: String,
  done: String,
) -> Nil {
  let assert Ok(pog.Returned(count: 1, ..)) =
    sql.date_task(connection, task, created, done)
  Nil
}

pub fn the_month_uses_completion_in_utc_and_only_this_board_test() -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let board = database.fresh("board")
  let complete = fn(board, done) {
    let task = database.task(store, board, [])
    database.complete(store, board, task)
    date_task(connection, task, "2024-01-31 23:59:57.1+00", done)
    task
  }
  let _ = complete(board, "2024-01-31 23:59:59.999999+00")
  let first = complete(board, "2024-01-31 19:00:00-05")
  let _ = complete(board, "2024-03-01 00:00:00+00")
  let _ = complete(database.fresh("board"), "2024-02-01 00:00:00+00")
  let _ = complete(board, "")
  assert task_outcomes.read(connection, board, "2024-02")
    == Ok([
      Completion(
        task_id: first,
        seconds: 2,
        final: Attempted(
          1,
          "worker-1",
          None,
          None,
          None,
          None,
          None,
          None,
          None,
        ),
        earlier: [],
        cycles: [],
      ),
    ])
}

pub fn import_does_not_date_work_already_done_elsewhere_test() -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let board = database.fresh("board")
  let complete = fn(task, key) {
    let assert Ok(tasks.Applied) = database.create(store, board, task, [])
    let assert Ok(lease) = database.claim(store, board, task, key)
    let assert Ok(tasks.Applied) =
      database.finish(store, board, task, lease.claim_no)
    date_task(connection, task, "2024-01-01 00:00+00", "2024-01-01 00:01+00")
  }
  let imported = database.fresh("import")
  complete(imported, imported)
  let open = database.fresh("import")
  complete(open, database.fresh("claim"))
  let assert Ok([completion]) = task_outcomes.read(connection, board, "2024-01")
  assert completion.task_id == open
}

pub fn the_last_claim_must_have_finished_test() -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let board = database.fresh("board")
  let task = database.reviewed(store, board)
  database.complete(store, board, task)
  assert tasks.send_back(
      store,
      board_id: board,
      task_id: task,
      claim_no: 1,
      note: None,
    )
    == Ok(tasks.Applied)
  let claim_no = database.start(store, board, task)
  assert tasks.release(store, board_id: board, task_id: task, claim_no:)
    == Ok(tasks.Applied)
  let assert Ok(pog.Returned(count: 1, ..)) =
    sql.force_status(connection, task, "done")
  date_task(connection, task, "2024-02-01 00:00+00", "2024-02-02 00:00+00")
  assert task_outcomes.read(connection, board, "2024-02") == Ok([])
}

pub fn all_claims_and_cycles_but_no_private_text_test() -> Nil {
  use connection <- database.with_db
  let store = tasks.postgres(connection)
  let goals = task_goals.postgres(connection)
  let board = database.fresh("board")
  let task = database.reviewed(store, board)
  let start = fn(worker_id) {
    let assert Ok(lease) =
      tasks.claim(
        store,
        board_id: board,
        task_id: task,
        worker_id:,
        claim_key: database.fresh("claim"),
        ttl_seconds: 60,
        assignee: None,
      )
    lease.claim_no
  }
  let first = start("agent/first")
  let cycle = task_goals.Key(task, first, 1)
  assert task_goals.open_cycle(goals, cycle, "session-a") == Ok(Nil)
  assert task_goals.sent(goals, cycle, 4, replaces: None) == Ok(Nil)
  assert task_goals.judge(
      goals,
      cycle,
      task_goals.Judged("turn", task_goals.Failed, "gaps", "digest", None, 0),
    )
    == Ok(Nil)
  let next = task_goals.Key(task, first, 2)
  assert task_goals.open_cycle(goals, next, "session-a") == Ok(Nil)
  assert task_goals.sent(goals, next, 5, replaces: None) == Ok(Nil)
  assert tasks.finish(
      store,
      board_id: board,
      task_id: task,
      claim_no: first,
      result: Some("private result"),
    )
    == Ok(tasks.Applied)
  assert tasks.send_back(
      store,
      board_id: board,
      task_id: task,
      claim_no: first,
      note: Some("private note"),
    )
    == Ok(tasks.Applied)
  let released = start("person/second")
  assert tasks.release(
      store,
      board_id: board,
      task_id: task,
      claim_no: released,
    )
    == Ok(tasks.Applied)
  let last = start("agent/third")
  assert task_goals.open_cycle(
      goals,
      task_goals.Key(task, last, 1),
      "session-b",
    )
    == Ok(Nil)
  assert database.finish(store, board, task, last) == Ok(tasks.Applied)
  assert tasks.accept(store, board_id: board, task_id: task, claim_no: last)
    == Ok(tasks.Applied)
  date_task(
    connection,
    task,
    "2024-02-28 23:59:59+00",
    "2024-02-29 23:59:59.999999+00",
  )
  assert task_outcomes.read(connection, board, "2024-02")
    == Ok([
      Completion(
        task_id: task,
        seconds: 86_400,
        final: Attempted(
          last,
          "agent/third",
          None,
          None,
          None,
          Some(Accepted),
          None,
          None,
          None,
        ),
        earlier: [
          Attempted(
            first,
            "agent/first",
            None,
            None,
            None,
            Some(SentBack),
            None,
            None,
            None,
          ),
          Attempted(
            released,
            "person/second",
            None,
            None,
            None,
            None,
            None,
            None,
            None,
          ),
        ],
        cycles: [
          Cycle(first, "session-a", Some(4), Some("turn")),
          Cycle(first, "session-a", Some(5), None),
          Cycle(last, "session-b", None, None),
        ],
      ),
    ])
}
