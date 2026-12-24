-- The key with this secret. Its request counts among those that its owner sent
-- in the same minute with any key, but only while the key works: whoever found
-- an old one must not use up the minute of the others.
with shown as (
  update api_keys.program_key
  set used_at = case
    when revoked_at is null and expires_at > now() then now()
    else used_at
  end
  where digest = $1
  returning
    id,
    owner,
    name,
    team,
    agent,
    revoked_at is not null as revoked,
    expires_at <= now() as expired
),
counted as (
  insert into api_keys.owner_minute as m (owner, minute, requests)
  select owner, date_trunc('minute', now()), 1
  from shown
  where not revoked and not expired
  on conflict (owner) do update
  set
    minute = greatest(m.minute, excluded.minute),
    requests = case when excluded.minute > m.minute then 1 else m.requests + 1 end
  returning requests
)
select
  shown.id,
  shown.owner,
  shown.name,
  shown.team,
  shown.agent,
  coalesce(shown.revoked, false) as revoked,
  coalesce(shown.expired, false) as expired,
  coalesce((select requests from counted), 0) as requests
from shown;
