-- Caller holds the card lock. A goal's later cycle replaces the earlier one.
insert into tasks.thread_run (task_id, claim_no, session_id, turn_id, starter)
select t.task_id, t.claim_no, $4, $5, $6 from tasks.task t
where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3 and t.status = 'running'
on conflict (task_id, claim_no) do update set turn_id = excluded.turn_id
where tasks.thread_run.session_id = excluded.session_id
  and tasks.thread_run.starter = excluded.starter;
