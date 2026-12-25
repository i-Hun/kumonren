-- Removes a schedule, with a note when it was refused.
update tasks.plan
set start_at = null, start_by = null, start_note = nullif($2, '')
where task_id = $1 and start_at is not null;
