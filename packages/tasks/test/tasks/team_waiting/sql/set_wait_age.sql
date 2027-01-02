-- Model a wait from before the freshness window, or a pre-migration entry.
update tasks.task
set waiting_since = clock_timestamp() - make_interval(hours => nullif($2::text, '')::integer)
where task_id = $1;
