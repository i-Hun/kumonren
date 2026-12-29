-- The immutable receipt of an approved list, as recorded by the hub.
select result
from mcp_calls.call
where turn_id = $1 and call_id = $2 and tool = 'call_tools';
