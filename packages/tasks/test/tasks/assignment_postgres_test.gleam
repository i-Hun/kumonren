//// Assignee, results and notes of attempts, and the audit of a recorded store.

import audit
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import pog
import task_assignments as assignments
import tasks
import tasks/db

const agent = Some("agent/team")

fn add(
  store: tasks.Store,
  board: String,
  id: String,
  assignee: Option(String),
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.create(
    store,
    board_id: board,
    task_id: id,
    title: "Secret title",
    body: "Secret body",
    acceptance: assignments.needs_review,
    parents: [],
    assignee:,
  )
}

fn claim(
  store: tasks.Store,
  board: String,
  id: String,
  assignee: Option(String),
) -> Result(tasks.Lease, tasks.Refusal) {
  tasks.claim(
    store,
    board_id: board,
    task_id: id,
    worker_id: "worker-1",
    claim_key: db.fresh("key"),
    ttl_seconds: 60,
    assignee:,
  )
}

fn finish(
  store: tasks.Store,
  board: String,
  id: String,
  claim_no: Int,
  result: Option(String),
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.finish(store, board_id: board, task_id: id, claim_no:, result:)
}

pub fn a_repeated_create_compares_the_first_assignee_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.fresh("task")
  assert add(store, board, id, agent) == Ok(tasks.Applied)
  assert db.assign(
      store,
      board,
      id,
      0,
      Some("person/a"),
      assignments.needs_review,
    )
    == Ok(tasks.Applied)
  assert add(store, board, id, agent) == Ok(tasks.Repeated)
  assert add(store, board, id, Some("person/a")) == Error(tasks.IdReused)
  let assert Ok(task) = tasks.get(store, board_id: board, task_id: id)
  assert task.assignee == Some("person/a")
  let assert Ok([listed]) = tasks.list(store, board_id: board)
  assert listed.assignee == Some("person/a")
}

pub fn a_task_is_assigned_only_before_it_starts_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.fresh("task")
  let assert Ok(_) = add(store, board, id, None)
  assert db.assign(store, board, id, 0, agent, assignments.no_review)
    == Ok(tasks.Applied)
  assert db.assign(store, board, id, 0, agent, assignments.no_review)
    == Ok(tasks.Repeated)
  let assert Ok(task) = tasks.get(store, board_id: board, task_id: id)
  assert task.acceptance == assignments.no_review
  let assert Ok(_) = claim(store, board, id, agent)
  assert db.assign(store, board, id, 0, agent, assignments.no_review)
    == Ok(tasks.Repeated)
  assert db.assign(store, board, id, 1, None, assignments.no_review)
    == Error(tasks.NotAllowed)
  assert db.assign(
      store,
      db.fresh("board"),
      id,
      0,
      agent,
      assignments.no_review,
    )
    == Error(tasks.UnknownTask)
}

pub fn a_claim_with_a_stale_assignee_is_refused_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.fresh("task")
  let assert Ok(_) = add(store, board, id, agent)
  assert claim(store, board, id, None) == Error(tasks.NotAllowed)
  let assert Ok(_) = claim(store, board, id, agent)
  db.expire(db, id)
  assert claim(store, board, id, Some("person/a")) == Error(tasks.NotAllowed)
  let assert Ok(lease) = claim(store, board, id, agent)
  assert lease.claim_no == 2
}

pub fn attempts_keep_results_and_notes_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.fresh("task")
  let assert Ok(_) = add(store, board, id, agent)
  assert assignments.attempts(store, board_id: board, task_id: id) == Ok([])
  let assert Ok(_) = claim(store, board, id, agent)
  assert finish(store, board, id, 1, Some("first")) == Ok(tasks.Applied)
  assert finish(store, board, id, 1, Some("other")) == Ok(tasks.Repeated)
  let send_back = fn(note) {
    tasks.send_back(store, board_id: board, task_id: id, claim_no: 1, note:)
  }
  assert send_back(Some("again")) == Ok(tasks.Applied)
  assert send_back(Some("changed")) == Ok(tasks.Repeated)
  let assert Ok(_) = claim(store, board, id, agent)
  assert finish(store, board, id, 2, None) == Ok(tasks.Applied)
  assert tasks.accept(store, board_id: board, task_id: id, claim_no: 1)
    == Error(tasks.StaleClaim)
  assert assignments.attempts(store, board_id: board, task_id: id)
    == Ok([
      assignments.Attempted(
        claim_no: 1,
        worker_id: "worker-1",
        result: Some("first"),
        note: Some("again"),
        answer: Some(assignments.SentBack),
      ),
      assignments.Attempted(
        claim_no: 2,
        worker_id: "worker-1",
        result: None,
        note: None,
        answer: None,
      ),
    ])
  assert assignments.attempts(store, board_id: db.fresh("board"), task_id: id)
    == Error(tasks.UnknownTask)
}

pub fn too_long_results_and_notes_are_refused_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let id = db.fresh("task")
  let assert Ok(_) = add(store, board, id, None)
  let assert Ok(_) = claim(store, board, id, None)
  assert finish(store, board, id, 1, Some(string.repeat("r", 100_001)))
    == Error(tasks.Invalid("result"))
  assert finish(store, board, id, 1, Some(string.repeat("r", 100_000)))
    == Ok(tasks.Applied)
  assert tasks.send_back(
      store,
      board_id: board,
      task_id: id,
      claim_no: 1,
      note: Some(string.repeat("n", 4001)),
    )
    == Error(tasks.Invalid("note"))
}

pub fn running_tasks_of_an_assignee_on_all_boards_oldest_first_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let assignee = db.fresh("agent")
  let start = fn(claimed) {
    let board = db.fresh("board")
    let id = db.fresh("task")
    let assert Ok(_) = add(store, board, id, Some(assignee))
    let assert Ok(_) = case claimed {
      True -> claim(store, board, id, Some(assignee))
      False -> Ok(tasks.Lease(0, 0))
    }
    #(board, id)
  }
  let first = start(True)
  let _ = start(False)
  let second = start(True)
  assert assignments.running(store, assignee:) == Ok([first, second])
}

pub fn every_applied_change_is_audited_once_test() -> Nil {
  use db <- db.with_db
  let person = db.fresh("person")
  let store = tasks.postgres_recorded(db, actor: audit.Person(person))
  let board = db.fresh("board")
  let id = db.fresh("task")
  let parent = db.fresh("task")
  let add_both = fn() {
    let _ = add(store, board, parent, None)
    add(store, board, id, None)
  }
  let twice = fn(call: fn() -> Result(tasks.Outcome, tasks.Refusal)) {
    assert call() == Ok(tasks.Applied)
    assert call() == Ok(tasks.Repeated)
  }
  let assert Ok(_) = add_both()
  let assert Ok(tasks.Repeated) = add_both()
  twice(fn() { db.assign(store, board, id, 0, agent, assignments.needs_review) })
  twice(fn() {
    tasks.link(store, board_id: board, parent_id: parent, child_id: id)
  })
  twice(fn() {
    tasks.unlink(store, board_id: board, parent_id: parent, child_id: id)
  })
  let assert Ok(_) = claim(store, board, id, agent)
  let assert Error(tasks.NotAllowed) = claim(store, board, id, agent)
  let assert Ok(_) =
    tasks.heartbeat(
      store,
      board_id: board,
      task_id: id,
      claim_no: 1,
      ttl_seconds: 60,
    )
  twice(fn() { tasks.release(store, board_id: board, task_id: id, claim_no: 1) })
  let assert Ok(_) = claim(store, board, id, agent)
  twice(fn() {
    tasks.block(
      store,
      board_id: board,
      task_id: id,
      claim_no: 2,
      reason: tasks.NeedsInput,
      note: "Secret block",
    )
  })
  twice(fn() { tasks.unblock(store, board_id: board, task_id: id, claim_no: 2) })
  let assert Ok(_) = claim(store, board, id, agent)
  twice(fn() { finish(store, board, id, 3, Some("Secret result")) })
  twice(fn() {
    tasks.send_back(
      store,
      board_id: board,
      task_id: id,
      claim_no: 3,
      note: Some("Secret note"),
    )
  })
  let assert Ok(_) = claim(store, board, id, agent)
  twice(fn() { finish(store, board, id, 4, None) })
  twice(fn() { tasks.accept(store, board_id: board, task_id: id, claim_no: 4) })
  twice(fn() { tasks.cancel(store, board_id: board, task_id: parent) })

  let entries = entries(db, person)
  assert list.map(entries, fn(entry) { entry.name })
    == [
      "task.create", "task.create", "task.assign", "task.link", "task.unlink",
      "task.claim", "task.release", "task.claim", "task.block", "task.unblock",
      "task.claim", "task.finish", "task.send_back", "task.claim", "task.finish",
      "task.accept", "task.cancel",
    ]
  assert list.all(entries, fn(entry) { entry.outcome == audit.Done })
  let assert [_, created, assigned, _, _, claimed, ..] = entries
  assert assigned.facts
    == dict.from_list([
      #("board", audit.Code(board)),
      #("assignee", audit.Code("agent/team")),
      #("review_required", audit.Code("true")),
    ])
  assert created.target == "task/" <> id
  assert created.facts == dict.from_list([#("board", audit.Code(board))])
  assert claimed.facts
    == dict.from_list([
      #("board", audit.Code(board)),
      #("claim_no", audit.Number(1)),
    ])
}

pub fn an_audited_assignment_names_nobody_or_a_hash_test() -> Nil {
  use db <- db.with_db
  let person = db.fresh("person")
  let store = tasks.postgres_recorded(db, actor: audit.Person(person))
  let board = db.fresh("board")
  let id = db.fresh("task")
  let name = Some("Анна Б")
  assert add(store, board, id, None) == Ok(tasks.Applied)
  assert db.assign(store, board, id, 0, name, assignments.needs_review)
    == Ok(tasks.Applied)
  assert db.assign(store, board, id, 1, None, assignments.no_review)
    == Ok(tasks.Applied)
  let assert [_, named, cleared] = entries(db, person)
  let assert Ok(audit.Code("sha256/" <> _)) = dict.get(named.facts, "assignee")
  assert dict.get(cleared.facts, "assignee") == Ok(audit.Code("none"))
  assert dict.get(cleared.facts, "review_required") == Ok(audit.Code("false"))
}

pub fn a_long_task_id_has_a_valid_target_test() -> Nil {
  use db <- db.with_db
  let person = db.fresh("person")
  let store = tasks.postgres_recorded(db, actor: audit.Person(person))
  let id = string.pad_end(db.fresh("task"), 128, "x")
  assert add(store, db.fresh("board"), id, None) == Ok(tasks.Applied)
  let assert [entry] = entries(db, person)
  assert string.starts_with(entry.target, "task.sha256/")
}

pub fn a_change_without_its_audit_entry_is_rolled_back_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres_recorded(db, actor: audit.Person("not a code"))
  let board = db.fresh("board")
  let assert Error(tasks.Failed(_)) = add(store, board, db.fresh("task"), None)
  assert tasks.list(store, board_id: board) == Ok([])
}

fn entries(db: pog.Connection, person: String) -> List(audit.Action) {
  read_from(db, 0)
  |> list.filter(fn(action) { action.actor == audit.Person(person) })
}

fn read_from(db: pog.Connection, after: Int) -> List(audit.Action) {
  let assert Ok(page) = audit.actions(db, after:, limit: 1000)
  case list.last(page) {
    Error(Nil) -> []
    Ok(last) ->
      list.append(
        list.map(page, fn(recorded) { recorded.action }),
        read_from(db, last.id),
      )
  }
}
