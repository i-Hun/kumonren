-- As if the operation had been admitted an hour ago.
update sessions.sandbox_operation
set admitted_at = clock_timestamp() - interval '1 hour'
where operation_id = lower($1);
