-- Two versions of one server are published one after the other.
select scope
from mcp_hub.server
where name = $1
for update;
