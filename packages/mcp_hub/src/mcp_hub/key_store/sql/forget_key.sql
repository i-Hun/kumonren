-- One row when this scope has such a server and there was a key.
delete from mcp_hub.server_key
using mcp_hub.server
where server_key.server = $1
  and server.name = server_key.server
  and server.scope = $2
returning server_key.server;
