-- The task is locked. The binding must still name this exact turn and claim.
select r.starter
from tasks.thread_run r
join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.task_id = $1 and t.claim_no = $2 and r.turn_id = $3
  and t.status = 'running' and t.lease_until > clock_timestamp()
for update of r;
