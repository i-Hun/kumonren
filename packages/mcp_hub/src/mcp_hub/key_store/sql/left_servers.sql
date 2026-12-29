-- The servers that a person disconnected.
select server
from mcp_hub.person_left
where person = $1;
