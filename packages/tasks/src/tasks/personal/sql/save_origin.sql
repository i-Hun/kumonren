insert into tasks.origin (task_id, session_id, turn_id)
select task_id, $3, $4 from tasks.task
where board_id = $1 and board_id like 'person/%' and task_id = $2
on conflict (task_id) do update set session_id = excluded.session_id
where tasks.origin.session_id = excluded.session_id and tasks.origin.turn_id = excluded.turn_id;
