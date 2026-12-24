import tasks
import tasks/db

pub fn a_task_of_another_board_is_unknown_to_every_call_test() -> Nil {
  use db <- db.with_db
  let store = tasks.postgres(db)
  let board = db.fresh("board")
  let other = db.fresh("board")
  let id = db.task(store, board, [])
  let mine = db.task(store, other, [])
  let claim_no = db.start(store, board, id)
  assert tasks.get(store, board_id: other, task_id: id)
    == Error(tasks.UnknownTask)
  assert db.claim(store, other, id, db.fresh("key")) == Error(tasks.UnknownTask)
  assert tasks.heartbeat(
      store,
      board_id: other,
      task_id: id,
      claim_no:,
      ttl_seconds: 60,
    )
    == Error(tasks.UnknownTask)
  assert db.finish(store, other, id, claim_no) == Error(tasks.UnknownTask)
  assert tasks.accept(store, board_id: other, task_id: id, claim_no:)
    == Error(tasks.UnknownTask)
  assert tasks.cancel(store, board_id: other, task_id: id)
    == Error(tasks.UnknownTask)
  assert tasks.link(store, board_id: other, parent_id: id, child_id: mine)
    == Error(tasks.UnknownTask)
  assert tasks.link(store, board_id: other, parent_id: mine, child_id: id)
    == Error(tasks.UnknownTask)
  assert tasks.unlink(store, board_id: other, parent_id: mine, child_id: id)
    == Error(tasks.UnknownTask)
  assert db.status(store, board, id) == tasks.Running
}
