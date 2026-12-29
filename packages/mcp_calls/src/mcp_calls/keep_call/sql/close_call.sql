-- Only a call that the hub did not let through.
update mcp_calls.call
set result = $3
where turn_id = $1 and call_id = $2 and allowed_at is null and result is null
returning call_id;
