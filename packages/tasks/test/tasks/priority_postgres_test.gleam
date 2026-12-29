import audit
import gleam/list
import gleam/option.{None, Some}
import task_assignments
import task_comments
import task_goals
import task_personal
import tasks
import tasks/database
import tasks/priority.{High, Low, Normal, Urgent}

fn add(
  store: tasks.Store,
  board: String,
  id: String,
  assignee: option.Option(String),
  wanted: priority.Priority,
) -> Result(tasks.Outcome, tasks.Refusal) {
  tasks.create_card(
    store,
    board_id: board,
    task_id: id,
    title: "Title",
    body: "Body",
    acceptance: task_assignments.no_review,
    parents: [],
    assignee:,
    model: None,
    chat_model: Some("Swift"),
    priority: wanted,
  )
}

/// Low is created first, so the order of creation alone would start it first.
fn four(
  store: tasks.Store,
  board: String,
  assignee: option.Option(String),
) -> List(String) {
  list.map([Low, Normal, Urgent, High], fn(priority) {
    let id = database.fresh("task")
    let assert Ok(tasks.Applied) = add(store, board, id, assignee, priority)
    id
  })
}

pub fn ready_personal_cards_are_dispatched_by_priority_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person/owner")
  let assert [low, normal, urgent, high] =
    four(tasks.postgres(db), board, Some("agent"))
  let assert Ok(found) = task_personal.dispatchable(db)
  assert list.filter_map(found, fn(card) {
      case card.board_id == board {
        True -> Ok(card.task_id)
        False -> Error(Nil)
      }
    })
    == [urgent, high, normal, low]
}

pub fn due_starts_are_listed_by_priority_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team/x")
  let goals = task_goals.postgres(db)
  let assert [low, normal, urgent, high] = four(tasks.postgres(db), board, None)
  // The lower the priority, the longer the start has been due.
  list.each([#(low, 1), #(normal, 2), #(high, 3), #(urgent, 4)], fn(card) {
    let assert Ok(Nil) =
      task_goals.schedule(goals, card.0, at: card.1, by: "bo")
  })
  let assert Ok(due) = task_goals.due(goals, now: 100)
  let mine =
    list.filter_map(due, fn(due) {
      case due.board_id == board {
        True -> Ok(due.task_id)
        False -> Error(Nil)
      }
    })
  // Leave no due start behind for the other tests.
  list.each(mine, fn(id) {
    let assert Ok(Nil) = task_goals.unschedule(goals, id, note: "test")
  })
  assert mine == [urgent, high, normal, low]
}

pub fn a_priority_is_part_of_the_create_request_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team/x")
  let store = tasks.postgres(db)
  let id = database.fresh("task")
  assert add(store, board, id, None, High) == Ok(tasks.Applied)
  assert add(store, board, id, None, High) == Ok(tasks.Repeated)
  assert add(store, board, id, None, Low) == Error(tasks.IdReused)
  assert database.get(store, board, id).priority == High
  let plain = database.task(store, board, [])
  assert database.get(store, board, plain).priority == Normal
  let assert Ok(all) = tasks.list_board(store, board)
  assert list.map(all, fn(task) { task.priority }) == [High, Normal]
}

pub fn a_priority_changes_once_per_request_until_the_card_closes_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("team/x")
  let store = tasks.postgres(db)
  let id = database.task(store, board, [])
  let set = fn(key, priority) {
    task_comments.prioritize(db, board, id, audit.Person("bo"), key, priority)
  }
  assert set("one", Urgent) == Ok(tasks.Applied)
  assert set("two", Low) == Ok(tasks.Applied)
  // A retry of an earlier request must not undo the later one.
  assert set("one", Urgent) == Ok(tasks.Repeated)
  assert set("one", High) == Error(tasks.IdReused)
  assert database.get(store, board, id).priority == Low
  // The request that made the card still replays after a change.
  assert database.create(store, board, id, []) == Ok(tasks.Repeated)
  assert tasks.cancel(store, board, id) == Ok(tasks.Applied)
  assert set("three", High) == Error(tasks.NotAllowed)
}
