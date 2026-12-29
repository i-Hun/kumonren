-- A repeat changes nothing.
insert into tasks.cycle (task_id, claim_no, cycle_no, session_id)
values ($1, $2, $3, $4)
on conflict (task_id, claim_no, cycle_no) do nothing;
