insert into tasks.handed (task_id, claim_no, comment_id, reason_digest)
values ($1, $2, $3, $4)
on conflict (task_id, claim_no, comment_id) do nothing;
