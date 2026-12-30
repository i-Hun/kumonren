-- One row when this scope has such a server: whether it was on before.
with server_before as (
  select name, enabled
  from mcp_hub.server
  where name = $1 and scope = $2
  for update
)
update mcp_hub.server
set enabled = $3, distribution_managed = server.distribution_managed or $4
from server_before
where server.name = server_before.name
returning server_before.enabled as was_enabled;
