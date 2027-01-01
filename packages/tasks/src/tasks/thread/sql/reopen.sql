-- Only the same automated run that completed, or that was stopped, may reopen
-- this card, and only while its owner has not answered it.
update tasks.task t set status = 'ready', completed_at = null,
  block_reason = null, block_note = null, block_code = null
from tasks.thread_run r
join tasks.claim c on c.task_id = r.task_id and c.claim_no >= r.claim_no
where t.board_id = $1 and t.task_id = $2
  and c.task_id = t.task_id and c.claim_no = t.claim_no
  and r.session_id = $3 and r.turn_id = $4 and r.starter = $5
  and c.owner_answer is null and (
    (t.status in ('done', 'review') and c.outcome = 'finished' and c.model is not null)
    or (t.status = 'blocked' and t.block_code = 'run_stopped' and c.outcome = 'blocked')
  );
