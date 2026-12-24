-- A key and whether it still works.
select
  id,
  owner,
  name,
  team,
  agent,
  revoked_at is not null as revoked,
  expires_at <= now() as expired
from api_keys.program_key
where id = $1;
