-- Advance once even for identical state: a successful CAS can permit an effect.
update tasks.task
set change_state = $3, change_version = change_version + 1
where task_id = $1 and change_version = $2 and change_operation is not null;
