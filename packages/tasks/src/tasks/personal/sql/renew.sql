-- Only the very same still-running, bound attempt may bridge a hub outage.
update tasks.task t set lease_until = clock_timestamp() + $4::int * interval '1 second'
from tasks.thread_run r where t.task_id = $1 and t.status = 'running'
  and t.claim_no = $2 and t.assignee = 'agent' and t.board_id = 'person/' || r.starter
  and r.task_id = t.task_id and r.claim_no = t.claim_no and r.turn_id = $3;
