-- A start that did not finish: it keeps its schedule.
update tasks.plan
set start_note = $2, start_tried = $3
where task_id = $1 and start_at is not null;
