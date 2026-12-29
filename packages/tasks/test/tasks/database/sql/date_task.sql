-- Place a synthetic journal entry on a month boundary. An empty completion is
-- a card finished before the completion time was recorded.
update tasks.task
set created_at = $2::text::timestamptz,
    completed_at = nullif($3::text, '')::timestamptz
where task_id = $1;
