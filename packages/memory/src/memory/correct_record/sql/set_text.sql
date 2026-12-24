update memory.record
set text = $2, updated_at = clock_timestamp()
where record_id = $1;
