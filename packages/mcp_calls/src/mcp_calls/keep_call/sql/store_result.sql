-- The first result stays.
update mcp_calls.call
set result = $3
where turn_id = $1 and call_id = $2 and result is null;
