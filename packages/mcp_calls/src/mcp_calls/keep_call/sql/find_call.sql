select digest, result
from mcp_calls.call
where turn_id = $1 and call_id = $2;
