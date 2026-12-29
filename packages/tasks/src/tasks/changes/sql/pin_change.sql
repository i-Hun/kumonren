-- Already pinned or erased: leave it alone. The caller compares the pin with
-- what it reads back under the same task lock. A standing card pins itself.
update tasks.task
set change_operation = $2, change_version = 0
where task_id = $1 and change_version is null and change_standing is null;
