-- Moves the end of a lease into the past, instead of waiting for it.
update tasks.task
set lease_until = clock_timestamp() - interval '1 second'
where task_id = $1 and status = 'running';
