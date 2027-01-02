-- The next key takes the place of the last one, if that is still there.
update mcp_hub.person_key
set sealed = $4,
  grant_version = gen_random_uuid(),
  expires_at = clock_timestamp() + nullif($5::int, 0) * interval '1 second',
  asked_at = null
where server = $1
  and person = $2
  and sealed = $3
returning true as kept;
