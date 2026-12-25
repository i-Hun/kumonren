-- A person disconnects a server, if there is one of this name.
insert into mcp_hub.person_left (server, person)
select name, $2::text
from mcp_hub.server
where name = $1
on conflict do nothing;
