//// A personal card that waits keeps its time through changes of the card. The
//// dispatcher would otherwise start it at once.

import gleam/option.{None, Some}
import pog
import task_assignments
import task_comments
import task_goals
import task_models
import tasks
import tasks/database
import tasks/priority.{Normal}

const later = 4_000_000_000

fn waiting(db: pog.Connection, board: String) -> String {
  let id = database.fresh("task")
  let assert Ok(tasks.Applied) =
    tasks.create_card(
      tasks.postgres(db),
      board_id: board,
      task_id: id,
      title: "Title",
      body: "Body",
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: Some("agent"),
      model: None,
      chat_model: Some("Swift"),
      priority: Normal,
    )
  let assert Ok(Nil) =
    task_goals.schedule(task_goals.postgres(db), id, at: later, by: "owner")
  id
}

fn starts(db: pog.Connection, id: String) -> option.Option(task_goals.Start) {
  let assert Ok(plan) = task_goals.plan(task_goals.postgres(db), id)
  plan.start
}

pub fn a_personal_card_keeps_its_time_through_changes_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/owner")
  let id = waiting(db, board)
  let kept = Some(task_goals.Start(later, "owner"))
  let assert Ok(tasks.Applied) =
    task_comments.edit(
      db,
      board,
      id,
      "owner",
      database.fresh("key"),
      "Clearer",
      "Text",
      fn(_, _, _, _) { Ok(Nil) },
    )
  assert starts(db, id) == kept
  let assert Ok(_) =
    task_models.configure(db, board, Some("Deep"), database.fresh("key"))
  assert starts(db, id) == kept
  let assert Ok(_) =
    task_models.choose(db, board, id, 0, Some("Swift"), database.fresh("key"))
  assert starts(db, id) == kept
  let assert Ok(Nil) = task_goals.set_goal(task_goals.postgres(db), id, None)
  assert starts(db, id) == kept
}
