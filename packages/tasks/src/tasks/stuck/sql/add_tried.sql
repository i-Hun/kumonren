insert into tasks.tried (task_id, decision, request_key)
select task_id, $2, $3 from tasks.origin where task_id = $1
on conflict (task_id, request_key) do nothing;
