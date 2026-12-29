-- Every server that was on, for a restored database.
update mcp_hub.server
set enabled = false
where enabled
returning name, scope;
