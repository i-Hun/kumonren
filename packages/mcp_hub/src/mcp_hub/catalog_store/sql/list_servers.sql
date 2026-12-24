-- Every server that is switched on.
select name, scope
from mcp_hub.server
where enabled
order by name;
