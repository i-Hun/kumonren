-- A backup does not know what its cards did after it was taken, so none of the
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
