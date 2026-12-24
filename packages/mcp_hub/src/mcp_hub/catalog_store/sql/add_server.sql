-- A name that is taken stays with its scope.
insert into mcp_hub.server (name, scope)
values ($1, $2)
on conflict (name) do nothing;
