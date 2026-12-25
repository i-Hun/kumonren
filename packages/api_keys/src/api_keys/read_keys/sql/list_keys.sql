-- The keys that nobody revoked, the newest first: of these owners, or of all.
select
  id,
  owner,
  name,
  team,
  agent,
  extract(epoch from created_at)::bigint as created_at,
  extract(epoch from expires_at)::bigint as expires_at,
  coalesce(extract(epoch from used_at), 0)::bigint as used_at,
  expires_at <= now() as expired
from api_keys.program_key
where (owner = any($1::text[]) or $2) and revoked_at is null
order by created_at desc, id;
