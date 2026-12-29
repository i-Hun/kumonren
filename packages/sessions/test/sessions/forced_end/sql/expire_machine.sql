-- Move the database deadline instead of waiting for an abandoned call.
update sessions.machine_call set deadline = clock_timestamp()
where delivery_id = $1;
