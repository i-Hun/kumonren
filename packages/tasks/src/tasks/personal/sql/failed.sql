-- A user return or unblock begins a fresh retry allowance. Lease
-- successors of an attempt do not consume the allowance.
update tasks.claim c set run_failure = $3, notice_code = nullif($4, '')
where c.task_id = $1 and c.claim_no = $2 and c.outcome is null
returning (select count(*) from tasks.claim earlier
  where earlier.task_id = c.task_id and earlier.run_failure is not null
  and earlier.claim_no < c.claim_no and earlier.claim_no > coalesce((
    select max(a.claim_no) from tasks.claim a where a.task_id = c.task_id
    and a.owner_answer is not null), 0)) as previous;
