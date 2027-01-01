-- The card is locked by binding. A stale opening, also one with the text of a
-- card that was erased since, must roll back its inbox write.
update tasks.claim c set opened = true from tasks.task t
where t.task_id = $1 and t.claim_no = $2 and t.status = 'running'
  and t.assignee = 'agent' and t.board_id = 'person/' || $3
  and c.task_id = t.task_id and c.claim_no = t.claim_no and not c.opened
  and not (t.title = '[erased]' and t.body = '')
  and c.worker_id = 'agent/' || $3
  and exists (select 1 from tasks.thread_run r where r.task_id = c.task_id
              and r.claim_no = c.claim_no and r.session_id = $4 and r.turn_id = $5);
