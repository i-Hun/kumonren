-- The tools that conversations called, the last called first: no argument and
-- no answer.
select session_id, tool
from mcp_calls.call
where session_id is not null
  -- A list of calls is no call of a tool: its rows are kept beside it.
  and (tool = 'send' or tool like '%/%')
group by session_id, tool
order by max(created_at) desc
limit 200;
