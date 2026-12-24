-- One row when this scope has such a server.
update mcp_hub.server
set enabled = $3
where name = $1 and scope = $2
returning name;
