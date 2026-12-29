-- A part added to a project reports to the conversation of the project.
insert into tasks.origin (task_id, session_id, turn_id)
select $1, session_id, turn_id from tasks.origin where task_id = $2
on conflict (task_id) do nothing;
