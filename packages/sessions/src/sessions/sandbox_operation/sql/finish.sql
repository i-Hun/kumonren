-- A late finish never looks up the current owner or clears any other operation.
update sessions.sandbox_operation set finished_at = clock_timestamp()
where operation_id = $1 and finished_at is null
returning operation_id;
