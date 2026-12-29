import audit
import gleam/dict
import gleam/option.{None, Some}
import task_assignments
import task_comments as comments
import task_goals
import tasks
import tasks/database
import tasks/database/sql

pub fn editing_keeps_the_original_create_identity_and_logs_no_text_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team")
  let store = tasks.postgres(db)
  let actor = database.fresh("member")
  let task = database.task(store, board, [])
  let edit = fn(key, title, body) {
    comments.edit(db, board, task, actor, key, title, body, fn(_, _, _, _) {
      Ok(Nil)
    })
  }
  assert edit("one", " ", "draft") == Error(tasks.Invalid("title"))
  assert edit("one", "A", "b\u{0000}c") == Error(tasks.Invalid("body"))
  assert edit("one", "A", "bc") == Ok(tasks.Applied)
  assert edit("one", "Ab", "c") == Error(tasks.IdReused)
  assert edit("two", "Final", "") == Ok(tasks.Applied)
  assert edit("one", "A", "bc") == Ok(tasks.Repeated)
  assert database.create(store, board, task, []) == Ok(tasks.Repeated)
  assert tasks.create(
      store,
      board_id: board,
      task_id: task,
      title: "Final",
      body: "",
      acceptance: task_assignments.no_review,
      parents: [],
      assignee: None,
    )
    == Error(tasks.IdReused)
  let card = database.get(store, board, task)
  assert card.title == "Final" && card.body == ""
  let filter = audit.Filter(Some(actor), Some("task.edit"), None, None, None)
  let assert Ok(#([first, second], None)) =
    audit.latest_actions(db, filter, below: None, limit: 10)
  assert first.action == second.action
  assert first.action.target == "task/" <> task
  assert first.action.facts == dict.from_list([#("board", audit.Code(board))])
}

pub fn evidence_check_sees_current_content_review_and_goal_or_refuses_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team")
  let store = tasks.postgres(db)
  let task = database.reviewed(store, board)
  let goals = task_goals.postgres(db)
  let goal = task_goals.Goal("test", task_goals.Judge, 1, None, None)
  let assert Ok(Nil) = task_goals.set_goal(goals, task, Some(goal))
  let assert Ok(Nil) = task_goals.schedule(goals, task, at: 111, by: "bob")
  let edit = fn(key, check) {
    comments.edit(db, board, task, "alice", key, "Update", "draft", check)
  }
  assert edit("one", fn(old, review, goal, _) {
      assert old == "Body" && review && goal
      Error(tasks.Invalid("evidence"))
    })
    == Error(tasks.Invalid("evidence"))
  assert database.get(store, board, task).body == "Body"
  let assert Ok(plan) = task_goals.plan(goals, task)
  assert plan.start == Some(task_goals.Start(111, "bob"))
  assert edit("one", fn(_, _, _, _) { Ok(Nil) }) == Ok(tasks.Applied)
  let assert Ok(updated) = task_goals.plan(goals, task)
  assert updated.start == None && updated.goal == Some(goal)
}

pub fn an_edit_waiting_for_the_card_rechecks_its_status_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let outcome =
    database.while_changed(
      db,
      fn(tx) { sql.force_status(tx, task, "cancelled") },
      fn() {
        comments.edit(
          db,
          board,
          task,
          "alice",
          "edit",
          "new",
          "",
          fn(_, _, _, _) { Ok(Nil) },
        )
      },
    )
  assert outcome == Error(tasks.NotAllowed)
  assert database.get(store, board, task).title == "Title"
}

pub fn release_does_not_make_task_editable_again_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let edit = fn(key) {
    comments.edit(
      db,
      board,
      task,
      "alice",
      key,
      "Update",
      "New",
      fn(_, _, _, _) { Ok(Nil) },
    )
  }
  assert comments.can_edit(database.get(store, board, task))
  assert edit("first") == Ok(tasks.Applied)
  let attempt = database.start(store, board, task)
  assert edit("first") == Ok(tasks.Repeated)
  assert edit("late") == Error(tasks.NotAllowed)
  let assert Ok(tasks.Applied) =
    tasks.release(store, board_id: board, task_id: task, claim_no: attempt)
  assert database.status(store, board, task) == tasks.Ready
  assert !comments.can_edit(database.get(store, board, task))
  assert edit("later") == Error(tasks.NotAllowed)
}

pub fn stale_assignment_and_plan_cannot_undo_evidence_guards_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team")
  let store = tasks.postgres(db)
  let task = database.reviewed(store, board)
  let goals = task_goals.postgres(db)
  let goal = task_goals.Goal("criterion", task_goals.Judge, 1, None, None)
  let assert Ok(Nil) = task_goals.set_goal(goals, task, Some(goal))
  let card = database.get(store, board, task)
  let assert Ok(tasks.Applied) =
    comments.edit(
      db,
      board,
      task,
      "alice",
      "one",
      "Evidence",
      "[evidence-required]",
      fn(_, _, _, _) { Ok(Nil) },
    )
  assert task_assignments.assign_if_current(
      store,
      board_id: board,
      task: card,
      seen: card.assignment_no,
      assignee: Some("person"),
      acceptance: task_assignments.no_review,
    )
    == Error(tasks.NotAllowed)
  assert task_goals.set_goal_if_current(goals, card, None)
    == Error(tasks.NotAllowed)
  assert task_goals.schedule_if_current(goals, card, at: 111, by: "alice")
    == Error(tasks.NotAllowed)
  let assert Ok(plan) = task_goals.plan(goals, task)
  assert plan.goal == Some(goal)
  assert database.get(store, board, task).acceptance
    == task_assignments.needs_review
}
