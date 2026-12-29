-- The first answer stays.
update mcp_calls.step
set done_at = clock_timestamp(), found = $4
where turn_id = $1 and list_id = $2 and number = $3 and done_at is null;
