-- Recovery keeps every receipt. Stop cancels unread comments: on explicit
-- continuation keep only read ones and leave the old addresses for erasure.
with receipts as (
  update tasks.thread_delivery set claim_no = $3
  where task_id = $1 and claim_no = $2 and $2 <> $3
    and ($5::boolean or comment_id = any($6::text[]))
)
update tasks.thread_run r set claim_no = $3, turn_id = $4
from tasks.task t
where r.task_id = $1 and r.claim_no = $2 and t.task_id = r.task_id
  and t.claim_no = $3 and t.status = 'running' and t.lease_until > clock_timestamp();
