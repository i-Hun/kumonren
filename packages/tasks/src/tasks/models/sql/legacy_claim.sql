-- The caller holds the card lock. A pre-model part receipt has no claim
-- number. Without a turn binding only the first claim cannot be a successor.
select c.claim_no
from tasks.claim c
left join tasks.thread_run r on r.task_id = c.task_id and r.claim_no = c.claim_no
where c.task_id = $1 and c.claim_no = $2 and c.worker_id = 'session/' || $3::text
  and c.model is null and c.outcome is null
  and ((r.session_id = $3 and r.turn_id = $4)
       or (r.turn_id is null and c.claim_no = 1));
