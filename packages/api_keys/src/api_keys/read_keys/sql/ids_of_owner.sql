-- Also revoked and expired keys: what was done to them stays in the log.
select id
from api_keys.program_key
where owner = $1;
