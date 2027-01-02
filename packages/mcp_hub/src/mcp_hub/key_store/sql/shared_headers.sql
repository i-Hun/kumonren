-- The header of the shared key of each of these servers that has one.
select server, header
from mcp_hub.server_key
where server = any($1::text[]);
