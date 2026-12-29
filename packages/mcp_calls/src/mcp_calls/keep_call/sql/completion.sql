-- Recovery needs the action, not the route or plan suffix, and never the answer.
select result is not null and split_part(digest, ':', 1) = $3::text as completed
from mcp_calls.call
where turn_id = $1 and call_id = $2;
