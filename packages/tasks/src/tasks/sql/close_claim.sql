-- How the attempt ended. The reason and the note are empty unless it blocked.
with queue_stop as (
  update tasks.thread_run r set stop_pending_at = clock_timestamp()
  from tasks.task t join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
  where $3 = 'cancelled' and t.task_id = $1 and t.claim_no = $2
    and r.task_id = t.task_id and r.claim_no = t.claim_no
    and t.status = 'cancelled' and t.assignee = 'agent' and t.board_id = 'person/' || r.starter
    and c.opened and c.worker_id = 'agent/' || r.starter
)
update tasks.claim
set outcome = $3, block_reason = nullif($4, ''), block_note = nullif($5, ''),
  notice_code = coalesce(nullif($6, ''), notice_code)
where task_id = $1 and claim_no = $2 and outcome is null;
