-- One row when there is such a server.
update mcp_hub.server
set enabled = $2
where name = $1
returning name;
