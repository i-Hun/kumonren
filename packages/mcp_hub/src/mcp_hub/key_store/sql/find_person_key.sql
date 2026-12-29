-- The key of one person for one server, encrypted.
select url, sealed
from mcp_hub.person_key
where server = $1
  and person = $2;
