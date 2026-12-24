-- The key with this secret. The request counts among those of the same minute.
update api_keys.program_key
set
  requests = case
    when date_trunc('minute', used_at) = date_trunc('minute', now())
      then requests + 1
    else 1
  end,
  used_at = now()
where digest = $1
returning
  id,
  person_id,
  name,
  team,
  agent,
  requests,
  revoked_at is not null as revoked,
  expires_at <= now() as expired;
