update tasks.task
set lease_until = clock_timestamp() + $2::int * interval '1 second'
where task_id = $1 and status = 'running';
