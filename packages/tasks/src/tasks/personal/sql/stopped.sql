-- A concurrent hub may have acknowledged the same stop or erased the binding.
update tasks.thread_run set stop_pending_at = null
where task_id = $1 and claim_no = $2 and session_id = $3 and turn_id = $4
  and stop_pending_at is not null;
