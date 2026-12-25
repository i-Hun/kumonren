-- The first reason stays.
update mcp_calls.step
set stopped = $4
where turn_id = $1 and list_id = $2 and number = $3
  and stopped is null and done_at is null;
