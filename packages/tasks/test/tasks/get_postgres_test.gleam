import tasks
import tasks/database

pub fn a_task_of_another_board_is_unknown_to_every_call_test() -> Nil {
  use database <- database.with_db
  let store = tasks.postgres(database)
  let board = database.fresh("board")
  let other = database.fresh("board")
  let id = database.task(store, board, [])
  let mine = database.task(store, other, [])
  let claim_no = database.start(store, board, id)
  assert tasks.get(store, board_id: other, task_id: id)
    == Error(tasks.UnknownTask)
  assert database.claim(store, other, id, database.fresh("key"))
    == Error(tasks.UnknownTask)
  assert tasks.heartbeat(
      store,
      board_id: other,
      task_id: id,
      claim_no:,
      ttl_seconds: 60,
    )
    == Error(tasks.UnknownTask)
  assert database.finish(store, other, id, claim_no) == Error(tasks.UnknownTask)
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
  assert database.status(store, board, id) == tasks.Running
}
