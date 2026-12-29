-- Every stored key, with the scope of its server. An empty person: the shared key.
select server.name as server,
  '' as person,
  server_key.header,
  server_key.url,
  server_key.sealed,
  server.scope
from mcp_hub.server_key
join mcp_hub.server on server.name = server_key.server
union all
select server.name,
  person_key.person,
  'authorization',
  person_key.url,
  person_key.sealed,
  server.scope
from mcp_hub.person_key
join mcp_hub.server on server.name = person_key.server
order by 1, 2;
