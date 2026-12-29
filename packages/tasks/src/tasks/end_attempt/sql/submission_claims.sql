-- The locked card has at most one binding across a recovery chain.
-- A cycle may have moved it; a settlement retry leaves it in place.
select c.claim_no, c.worker_id, c.claim_key, c.outcome,
  r.session_id, r.turn_id, r.starter
from tasks.claim c
left join tasks.thread_run r on r.task_id = c.task_id and r.claim_no = c.claim_no
where c.task_id = $1 and c.claim_no between $2 and $3
order by c.claim_no;
