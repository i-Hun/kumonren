//// This module contains the code to run the sql queries defined in
//// `./src/tasks/restore/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A backup does not know what its cards did after it was taken, so none of the
/// agent's starts by itself. A card that waits keeps its attempts as they are.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_agent_cards(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A backup does not know what its cards did after it was taken, so none of the
-- agent's starts by itself. A card that waits keeps its attempts as they are.
with held as (
  select task_id, claim_no, status from tasks.task
  where assignee = 'agent' and status in ('ready', 'running')
  for update
), ended as (
  update tasks.claim c set outcome = 'blocked', block_reason = 'needs_input',
    block_note = $1, notice_code = 'restored'
  from held h
  where h.status = 'running' and c.task_id = h.task_id and c.claim_no = h.claim_no
), silenced as (
  -- An old event would wake a conversation, which may act again.
  delete from tasks.notice
)
update tasks.task t set status = 'blocked', board_position = null,
  lease_until = null, block_reason = 'needs_input', block_note = $1,
  block_code = 'restored'
from held h where t.task_id = h.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
