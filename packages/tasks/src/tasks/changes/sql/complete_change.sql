-- Once: a pinned or erased card is left alone.
update tasks.task
set change_operation = $2, change_version = 0
where task_id = $1 and change_standing is not null and change_version is null;
