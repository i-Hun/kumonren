-- Rotate the batch before contacting sessions so a failing stop cannot starve others.
with batch as (
  select task_id, claim_no from tasks.thread_run
  where stop_pending_at is not null
  order by stop_pending_at, task_id limit 50 for update skip locked
)
update tasks.thread_run r set stop_pending_at = clock_timestamp()
from batch b where r.task_id = b.task_id and r.claim_no = b.claim_no
returning r.task_id, r.claim_no, r.session_id, r.turn_id;
