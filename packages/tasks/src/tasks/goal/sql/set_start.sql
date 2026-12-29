-- Schedules the start of a card that has not started.
insert into tasks.plan as p (task_id, mode, start_at, start_by, start_claim)
select task_id, 'classic', $2, $3, claim_no
from tasks.task
where task_id = $1 and status in ('todo', 'ready')
for update
on conflict (task_id) do update set
  start_at = excluded.start_at,
  start_by = excluded.start_by,
  start_claim = excluded.start_claim,
  start_note = null,
  start_tried = null
returning p.task_id;
