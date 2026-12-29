-- Every server that is switched on.
select name, scope, coalesce(teams, '{}') as teams
from mcp_hub.server
where enabled
order by name;
