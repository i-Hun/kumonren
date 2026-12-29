-- The digest stored under a name that was already taken.
select sha256
from mcp_hub.document
where name = $1;
