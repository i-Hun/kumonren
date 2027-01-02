-- The tools that conversations called, the last called first: no argument and
-- no answer.
select session_id, tool, turn_id
from (
  select distinct on (session_id, tool) session_id, tool, turn_id, created_at
  from mcp_calls.call
  where session_id is not null
    -- A list of calls is no call of a tool: its rows are kept beside it.
    and (tool = 'send' or tool like '%/%')
  order by session_id, tool, created_at desc, turn_id desc, call_id desc
) latest
order by created_at desc
limit 200;
