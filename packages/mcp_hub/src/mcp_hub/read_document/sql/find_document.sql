-- The document stored under this name, if any.
select name, sha256, body
from mcp_hub.document
where name = $1;
