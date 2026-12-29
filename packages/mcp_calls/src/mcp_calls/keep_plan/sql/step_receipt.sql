-- The gateway sees the canonical row id, with an extra number on later looks.
-- Keep the step visible even when its list receipt is missing: never fall back
-- to treating a plan as an independent call.
select s.list_id, coalesce(c.result, '') as receipt
from mcp_calls.step s
left join mcp_calls.call c
  on c.turn_id = s.turn_id and c.call_id = s.list_id and c.tool = 'call_tools'
where s.turn_id = $1
  and (s.list_id || '/' || s.number = $2::text
    or (s.looks > 0 and s.list_id || '/' || s.number || '/' || s.looks = $2::text));
