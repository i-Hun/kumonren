-- The standing card whose current attempt is this very turn of this session:
-- the agent's dispatched attempt, never a claim that a conversation made.
select t.task_id
from tasks.thread_run r
join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
where t.board_id = $1 and r.session_id = $2 and r.turn_id = $3
  and c.opened and c.worker_id = 'agent/' || r.starter
  and t.change_standing is not null
  and t.status = 'running' and t.lease_until > clock_timestamp();
