-- Only the same completed automated run may reopen this card.
update tasks.task t set status = 'ready', completed_at = null
from tasks.thread_run r
join tasks.claim c on c.task_id = r.task_id and c.claim_no >= r.claim_no
where t.board_id = $1 and t.task_id = $2 and t.status = 'done'
  and c.task_id = t.task_id and c.claim_no = t.claim_no
  and r.session_id = $3 and r.turn_id = $4 and r.starter = $5
  and c.outcome = 'finished' and c.owner_answer is null and c.model is not null;
