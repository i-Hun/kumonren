-- The longer an address has been failing, the longer nothing is sent to it: from
-- five seconds to five minutes. So one that is down does not hold up the others.
-- The salt says that it is still the address that failed.
update webhooks.address
set
  failing_since = coalesce(failing_since, now()),
  paused_until = now() + least(
    greatest(now() - failing_since, interval '5 seconds'),
    interval '5 minutes'
  )
where key_id = $1 and salt = $2;
