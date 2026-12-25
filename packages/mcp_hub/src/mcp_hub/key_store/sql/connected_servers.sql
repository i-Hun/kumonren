-- The servers for which a person has a key, with the address that it is for.
select server, url
from mcp_hub.person_key
where person = $1;
