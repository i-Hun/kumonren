insert into tasks.notice (task_id, claim_no, event, comment_id)
select task_id, $2, $3, $4 from tasks.origin where task_id = $1
on conflict (task_id, claim_no, event, comment_id) do nothing;
