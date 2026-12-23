-- A key that another task got at the same moment inserts nothing.
insert into tasks.claim (task_id, claim_no, claim_key, worker_id)
values ($1, $2, $3, $4)
on conflict (claim_key) do nothing;
