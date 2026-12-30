-- A staged name is off from the first write.
insert into mcp_hub.server (name, scope, enabled)
values ($1, $2, false);
