-- The key of one server, encrypted.
select server, header, url, sealed
from mcp_hub.server_key
where server = $1;
