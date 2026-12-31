-- Share the server row with other key saves, but not with catalog changes.
-- The scope and active state are checked again if a catalog writer was ahead.
select name
from mcp_hub.server
where name = $1 and scope = $2 and enabled
for share;
