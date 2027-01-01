-- As `connected_servers.sql`, for each of these people.
select person, server, url
from mcp_hub.person_key
where person = any($1::text[]);
