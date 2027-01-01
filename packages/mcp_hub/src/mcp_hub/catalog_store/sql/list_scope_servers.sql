-- Every server of these scopes, also those that are switched off.
select name, scope, coalesce(teams, '{}') as teams, enabled
from mcp_hub.server
where scope = any($1::text[])
order by name;
