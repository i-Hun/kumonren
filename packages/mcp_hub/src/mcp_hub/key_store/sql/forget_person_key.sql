-- One row, with the scope of the server, when this person had a key for it.
delete from mcp_hub.person_key
using mcp_hub.server
where person_key.server = $1
  and person_key.person = $2
  and server.name = person_key.server
returning server.scope;
