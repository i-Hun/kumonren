select number, found
from mcp_calls.step
where turn_id = $1 and list_id = $2 and number = any($3::integer[])
  and found is not null;
