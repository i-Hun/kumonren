-- Whoever repeats the request never saw the secret, so the key gets the new one.
-- No row: a program has used the key, or the repeat asks for another key.
insert into api_keys.program_key as k (
  id,
  digest,
  person_id,
  request_key,
  name,
  team,
  agent,
  expires_at
)
values (
  $1,
  $2,
  $3,
  $4,
  $5,
  nullif($6::text, ''),
  nullif($7::text, ''),
  now() + make_interval(secs => $8)
)
on conflict (person_id, request_key) do update
set
  digest = excluded.digest,
  expires_at = excluded.expires_at
where k.used_at is null
  and k.revoked_at is null
  and k.name = excluded.name
  and k.team is not distinct from excluded.team
  and k.agent is not distinct from excluded.agent
returning k.id, extract(epoch from k.expires_at)::bigint as expires_at;
