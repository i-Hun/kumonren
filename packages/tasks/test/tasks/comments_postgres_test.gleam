import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import storage
import task_comments as comments
import task_threads
import tasks
import tasks/database

fn change(
  db: pog.Connection,
  board: String,
  task: String,
  actor: String,
  key: String,
  action: String,
  id: String,
  text: String,
) -> Result(tasks.Outcome, tasks.Refusal) {
  use tx <- storage.transaction(db, on_failure: fn(_) { tasks.TryAgain })
  comments.change(tx, board, task, actor, key, action, id, text)
}

pub fn concurrent_add_is_one_attributed_comment_on_one_card_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("team")
  let task = database.task(store, board, [])
  let add = fn() { change(db, board, task, "alice", "key", "add", "one", "Hi") }
  let outcomes = database.at_once([add, add, add])
  assert list.count(outcomes, fn(x) { x == Ok(tasks.Applied) }) == 1
  assert list.count(outcomes, fn(x) { x == Ok(tasks.Repeated) }) == 2
  assert change(db, board, task, "alice", "key", "add", "one", "Bye")
    == Error(tasks.IdReused)
  let assert Ok([one]) = comments.list(db, board, task)
  assert one.author == "alice"
  assert one.kind == "person"
  assert one.text == "Hi"
  assert one.edited == False
  assert one.turn_id == None
  assert comments.list(db, "other", task) == Error(tasks.UnknownTask)
  assert change(db, "other", task, "alice", "key", "add", "one", "Hi")
    == Error(tasks.UnknownTask)
  assert database.get(store, board, task).comment_count == 1
  let assert Ok([card]) = tasks.list(store, board_id: board)
  assert card.comment_count == 1
}

pub fn author_can_edit_then_delete_and_old_retries_do_not_restore_text_test() -> Nil {
  use db <- database.with_db
  let board = database.fresh("person")
  let store = tasks.postgres(db)
  let task = database.task(store, board, [])
  let send = fn(actor, key, action, text) {
    change(db, board, task, actor, key, action, "one", text)
  }
  assert send("alice", "a", "add", " \n ") == Error(tasks.Invalid("text"))
  assert send("alice", "a", "add", string.repeat("x", 4001))
    == Error(tasks.Invalid("text"))
  assert send("alice", "a", "add", "First") == Ok(tasks.Applied)
  assert change(db, board, task, "bob", "b", "add", "two", "Second")
    == Ok(tasks.Applied)
  assert send("bob", "x", "edit", "Changed") == Error(tasks.NotAllowed)
  assert send("bob", "y", "delete", "") == Error(tasks.NotAllowed)
  let assert Ok([first, second]) = comments.list(db, board, task)
  assert first.text == "First" && second.text == "Second"
  assert send("alice", "e", "edit", "Changed") == Ok(tasks.Applied)
  assert send("alice", "e", "edit", "Changed") == Ok(tasks.Repeated)
  let assert Ok([edited, unchanged]) = comments.list(db, board, task)
  assert unchanged == second
  assert edited.edited && edited.version == first.version + 1
  assert edited.created_at == first.created_at && edited.text == "Changed"
  assert send("alice", "d", "delete", "") == Ok(tasks.Applied)
  assert send("alice", "d", "delete", "") == Ok(tasks.Repeated)
  assert send("alice", "a", "add", "First") == Ok(tasks.Repeated)
  assert send("alice", "e", "edit", "Changed") == Ok(tasks.Repeated)
  assert comments.list(db, board, task) == Ok([second])
  assert database.get(store, board, task).comment_count == 1
}

pub fn post_requires_exact_live_turn_and_answering_starter_test() -> Nil {
  use db <- database.with_db
  let store = tasks.postgres(db)
  let board = database.fresh("team")
  let task = database.task(store, board, [])
  let claim = database.start(store, board, task)
  let turn = database.fresh("turn")
  let send = fn(turn, id, kind, author, question) {
    use tx <- storage.transaction(db, on_failure: fn(_) { tasks.TryAgain })
    comments.post(
      tx,
      board,
      task,
      claim,
      turn,
      id,
      kind,
      author,
      "Reply",
      question,
    )
  }
  let reply = fn(turn) { send(turn, "reply", "agent", "agent", None) }
  assert reply(turn) == Error(tasks.StaleClaim)
  let run = task_threads.Run(board, task, claim, turn, turn, "alice")
  let assert Ok(True) =
    storage.transaction(db, on_failure: fn(_) { tasks.TryAgain }, run: fn(tx) {
      task_threads.bind(tx, run)
    })
  assert reply("other") == Error(tasks.StaleClaim)
  assert reply(turn) == Ok(tasks.Applied)
  assert reply(turn) == Ok(tasks.Repeated)
  assert change(db, board, task, "agent", "e", "edit", "reply", "Spoof")
    == Error(tasks.NotAllowed)
  assert send(turn, "q", "question", "agent", Some("ask")) == Ok(tasks.Applied)
  assert send(turn, "a", "answer", "bob", Some("ask"))
    == Error(tasks.NotAllowed)
  assert send(turn, "a", "answer", "alice", Some("ask")) == Ok(tasks.Applied)
  let assert Ok([agent, question, answer]) = comments.list(db, board, task)
  assert agent.kind == "agent" && agent.turn_id == Some(turn)
  assert question.kind == "question" && question.question_id == Some("ask")
  assert answer.author == "alice" && answer.question_id == Some("ask")
  assert change(db, board, task, "alice", "d", "delete", "a", "")
    == Error(tasks.NotAllowed)
  database.expire(db, task)
  assert send(turn, "late", "agent", "agent", None) == Error(tasks.StaleClaim)
}
