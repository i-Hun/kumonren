-- Who may use a server: no team means everybody in its scope. One row, with
-- whether that is new.
with server_before as (
  select name, teams
  from mcp_hub.server
  where name = $1
  for update
)
update mcp_hub.server
set teams = nullif($2::text[], '{}')
from server_before
where server.name = server_before.name
returning server.teams is distinct from server_before.teams as changed;
