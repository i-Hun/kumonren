with notify_origin as (
  insert into tasks.notice (task_id, claim_no, event)
  select t.task_id, t.claim_no, 'blocked' from tasks.task t
  join tasks.origin o on o.task_id = t.task_id
  where t.task_id = $1
)
update tasks.task
set status = 'blocked', board_position = null,
  lease_until = null, block_reason = $2, block_note = $3,
  block_code = nullif($4, '')
where task_id = $1;
