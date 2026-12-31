-- The last answers of the tools of one server in a conversation, and the address
-- that each of them opened.
select address, result
from mcp_calls.call
where session_id = $1 and split_part(tool, '/', 1) = $2
  and allowed_at is not null and result is not null
order by created_at desc
limit 200;
