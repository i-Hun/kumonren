//// Discussion and corrections of a card. The hub authenticates the actor and
//// checks board membership. A change and its delivery share the caller's
//// transaction. The task lock orders them with claims and completed attempts.

import audit
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import task_assignments
import tasks
import tasks/checks
import tasks/comments/sql
import tasks/domain
import tasks/persistence
import tasks/postgres as shared
import tasks/priority.{type Priority}
import tasks/sql as task_sql

pub type Comment {
  Comment(
    id: String,
    author: String,
    kind: String,
    text: String,
    created_at: String,
    edited: Bool,
    version: Int,
    question_id: Option(String),
    turn_id: Option(String),
  )
}

/// Oldest first, including replies from earlier attempts.
pub fn list(
  db: pog.Connection,
  board: String,
  task: String,
) -> Result(List(Comment), tasks.Refusal) {
  use _ <- result.try(valid(checks.check_task(board, task)))
  use found <- result.try(query(sql.list_comments(db, board, task)))
  case found.rows {
    [] -> {
      // An empty discussion is different from a card of another board.
      use _ <- result.map(tasks.get(tasks.postgres(db), board, task))
      []
    }
    rows -> Ok(list.map(rows, comment))
  }
}

fn comment(row: sql.ListCommentsRow) -> Comment {
  Comment(
    id: row.comment_id,
    author: row.author,
    kind: row.kind,
    text: row.body,
    created_at: row.created_at,
    edited: row.version > 1,
    version: row.version,
    question_id: row.question_id,
    turn_id: row.turn_id,
  )
}

/// `id` is server-generated on add. On edit and delete only the writer of
/// an ordinary comment can change it, never a question or the answer given.
pub fn change(
  tx: pog.Connection,
  board: String,
  task: String,
  actor: String,
  key: String,
  action: String,
  id: String,
  text: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.check_identifier(id, "id")))
  use _ <- result.try(case action {
    "add" | "edit" -> valid(checks.comment(text, 4000))
    "delete" if text == "" -> Ok(Nil)
    "delete" -> Error(tasks.Invalid("text"))
    _ -> Error(tasks.Invalid("action"))
  })
  let name = "task.comment." <> action
  use <- once(tx, board, task, key, [name, actor, id, text])
  let written = case action {
    "add" -> sql.insert_comment(tx, task, id, actor, "person", text, "", "")
    "edit" -> sql.edit_comment(tx, task, id, actor, text)
    _ -> sql.delete_comment(tx, task, id, actor)
  }
  use result <- result.try(query(written))
  use <- bool.guard(result.count == 0 && action == "add", Error(tasks.IdReused))
  use <- bool.guard(result.count == 0, Error(tasks.NotAllowed))
  record(tx, board, task, audit.Person(actor), name, id)
}

/// The current turn posts its own messages and questions; an answer names
/// the starter. Unlike a member's comment, none of these steer the agent.
pub fn post(
  tx: pog.Connection,
  board: String,
  task: String,
  claim_no: Int,
  turn_id: String,
  id: String,
  kind: String,
  author: String,
  text: String,
  question_id: Option(String),
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.check_identifier(id, "id")))
  use _ <- result.try(valid(checks.comment(text, 100_000)))
  use question <- result.try(case kind, question_id {
    "agent", None -> Ok("")
    "question", Some(q) | "answer", Some(q) -> {
      use _ <- result.map(valid(checks.check_identifier(q, "question_id")))
      q
    }
    _, _ -> Error(tasks.Invalid("kind"))
  })
  let name = "task.comment." <> kind
  use <- once(tx, board, task, "post/" <> id, [
    name,
    author,
    int.to_string(claim_no),
    turn_id,
    question,
    text,
  ])
  use binding <- result.try(
    query(sql.turn_starter(tx, task, claim_no, turn_id)),
  )
  use starter <- result.try(case binding.rows {
    [row] -> Ok(row.starter)
    _ -> Error(tasks.StaleClaim)
  })
  use actor <- result.try(case kind, author {
    "answer", person if person == starter -> Ok(audit.Person(person))
    "agent", "agent" | "question", "agent" -> Ok(audit.Engine)
    _, _ -> Error(tasks.NotAllowed)
  })
  use written <- result.try(
    query(sql.insert_comment(
      tx,
      task,
      id,
      author,
      kind,
      text,
      turn_id,
      question,
    )),
  )
  use <- bool.guard(written.count == 0, Error(tasks.IdReused))
  record(tx, board, task, actor, name, id)
}

pub fn can_edit(task: tasks.Task) -> Bool {
  task.claim_no == 0
  && { task.status == tasks.Todo || task.status == tasks.Ready }
}

/// Check the evidence rule on the locked card, with its actual review and
/// plan settings, not on the values a caller saw before the transaction.
pub fn edit(
  db: pog.Connection,
  board: String,
  task: String,
  actor: String,
  key: String,
  title: String,
  body: String,
  check: fn(String, Bool, Bool, Bool) -> Result(Nil, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  rewrite(db, board, task, actor, key, title, body, can_edit, check)
}

/// As `edit`, for a blocked card: its next attempt reads the new text.
pub fn correct(
  db: pog.Connection,
  board: String,
  task: String,
  actor: String,
  key: String,
  title: String,
  body: String,
  check: fn(String, Bool, Bool, Bool) -> Result(Nil, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  let blocked = fn(card: tasks.Task) { card.status == tasks.Blocked }
  rewrite(db, board, task, actor, key, title, body, blocked, check)
}

fn rewrite(
  db: pog.Connection,
  board: String,
  task: String,
  actor: String,
  key: String,
  title: String,
  body: String,
  allowed: fn(tasks.Task) -> Bool,
  check: fn(String, Bool, Bool, Bool) -> Result(Nil, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.edit(title, body)))
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  use <- once(tx, board, task, key, ["task.edit", actor, title, body])
  use card <- result.try(tasks.get(tasks.postgres(tx), board, task))
  use <- bool.guard(!allowed(card), Error(tasks.NotAllowed))
  use plan <- result.try(query(sql.has_goal(tx, task)))
  use has_goal <- result.try(case plan.rows {
    [row] -> Ok(row.has_goal)
    _ -> Error(tasks.Failed("expected the task's plan status"))
  })
  let review = card.acceptance == task_assignments.needs_review
  use _ <- result.try(check(card.body, review, has_goal, card.agent_review))
  use <- bool.guard(card.title == title && card.body == body, Ok(Nil))
  let original = shared.digest([card.title, card.body])
  use _ <- result.try(
    shared.changed(sql.edit_task(tx, task, title, body, original))
    |> tasks.answered(fn(x) { x }),
  )
  shared.record(
    tx,
    persistence.Recorded(audit.Person(actor)),
    "task.edit",
    board,
    task,
    None,
  )
  |> tasks.answered(fn(x) { x })
}

/// A priority only orders the start, so an open card takes one in any status.
/// A retry after a later change must not undo it.
pub fn prioritize(
  db: pog.Connection,
  board: String,
  task: String,
  actor: audit.Actor,
  key: String,
  wanted: Priority,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use tx <- storage.transaction(db, on_failure: tasks.failure)
  let fields = ["task.priority", priority.to_text(wanted)]
  use <- once(tx, board, task, key, fields)
  use card <- result.try(tasks.get(tasks.postgres(tx), board, task))
  use <- bool.guard(
    card.status == tasks.Done || card.status == tasks.Cancelled,
    Error(tasks.NotAllowed),
  )
  use <- bool.guard(card.priority == wanted, Ok(Nil))
  use _ <- result.try(
    shared.changed(sql.set_priority(tx, task, priority.rank(wanted)))
    |> tasks.answered(fn(x) { x }),
  )
  shared.record_facts(
    tx,
    persistence.Recorded(actor),
    "task.priority",
    board,
    task,
    [
      #("priority", audit.Code(priority.to_text(wanted))),
    ],
  )
  |> tasks.answered(fn(x) { x })
}

/// A retry after an edit, deletion or a new claim must not apply old text.
/// Only a digest and the request key survive, never an old body.
fn once(
  tx: pog.Connection,
  board: String,
  task: String,
  key: String,
  fields: List(String),
  apply: fn() -> Result(Nil, tasks.Refusal),
) -> Result(tasks.Outcome, tasks.Refusal) {
  use _ <- result.try(valid(checks.check_task(board, task)))
  use locked <- result.try(query(task_sql.lock_task(tx, board, task)))
  use <- bool.guard(locked.count == 0, Error(tasks.UnknownTask))
  let digest = shared.digest(fields)
  use previous <- result.try(query(sql.read_request(tx, task, key)))
  case previous.rows {
    [] -> {
      use _ <- result.try(apply())
      use _ <- result.map(query(sql.record_request(tx, task, key, digest)))
      tasks.Applied
    }
    [row] if row.digest == digest -> Ok(tasks.Repeated)
    _ -> Error(tasks.IdReused)
  }
}

fn record(
  tx: pog.Connection,
  board: String,
  task: String,
  actor: audit.Actor,
  name: String,
  id: String,
) -> Result(Nil, tasks.Refusal) {
  shared.record_facts(tx, persistence.Recorded(actor), name, board, task, [
    #("comment", audit.Code(id)),
  ])
  |> tasks.answered(fn(x) { x })
}

fn valid(rule: Result(Nil, domain.Refusal)) -> Result(Nil, tasks.Refusal) {
  rule |> shared.rule |> tasks.answered(fn(x) { x })
}

fn query(
  returned: Result(pog.Returned(a), pog.QueryError),
) -> Result(pog.Returned(a), tasks.Refusal) {
  returned |> shared.query |> tasks.answered(fn(x) { x })
}
