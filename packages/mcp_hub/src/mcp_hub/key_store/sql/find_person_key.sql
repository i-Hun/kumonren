-- The key of one person for one server, encrypted.
select url, sealed, uuid_send(grant_version) as grant_version
from mcp_hub.person_key
where server = $1
  and person = $2;
