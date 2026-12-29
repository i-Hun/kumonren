-- The provider takes this key no more. Another one stays.
delete from mcp_hub.person_key
using mcp_hub.server
where person_key.server = $1
  and person_key.person = $2
  and person_key.sealed = $3
  and server.name = person_key.server
returning server.scope;
