-- A person disconnects a server, if there is one of this name. The row is locked
-- also when it was there.
insert into mcp_hub.person_left (server, person)
select name, $2::text
from mcp_hub.server
where name = $1
on conflict (server, person) do update
set left_at = person_left.left_at;
