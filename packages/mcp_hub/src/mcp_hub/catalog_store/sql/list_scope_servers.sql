-- Every server of a scope, also those that are switched off.
select name, scope, coalesce(teams, '{}') as teams, enabled
from mcp_hub.server
where scope = $1
order by name;
