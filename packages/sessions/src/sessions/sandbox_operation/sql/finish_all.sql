-- Nothing of the launcher of a restored database is still on its way.
update sessions.sandbox_operation set finished_at = clock_timestamp()
where finished_at is null;
