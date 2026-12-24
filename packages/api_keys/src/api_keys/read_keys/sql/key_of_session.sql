-- The key of a conversation, and whether it still works.
select
  k.id,
  k.owner,
  k.revoked_at is not null as revoked,
  k.expires_at <= now() as expired
from api_keys.session s
join api_keys.program_key k on k.id = s.key_id
where s.session_id = $1;
