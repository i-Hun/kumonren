-- One key for a server and a person: a new one takes the place of the last. Zero
-- seconds: nobody knows how long it holds.
insert into mcp_hub.person_key (server, person, url, sealed, expires_at)
values (
  $1,
  $2,
  $3,
  $4,
  clock_timestamp() + nullif($5::int, 0) * interval '1 second'
)
on conflict (server, person) do update
set url = excluded.url,
  sealed = excluded.sealed,
  grant_version = gen_random_uuid(),
  expires_at = excluded.expires_at,
  asked_at = null,
  changed_at = clock_timestamp();
