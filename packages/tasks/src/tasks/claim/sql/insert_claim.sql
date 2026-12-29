-- A key that another task got at the same moment inserts nothing.
insert into tasks.claim (task_id, claim_no, claim_key, worker_id, model, model_source)
values ($1, $2, $3, $4, nullif($5, ''), nullif($6, ''))
on conflict (claim_key) do nothing;
