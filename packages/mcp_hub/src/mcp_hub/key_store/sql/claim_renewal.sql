-- One call at a time asks the provider. One that died leaves the turn to the next
-- after half a minute, longer than any question to a provider lasts.
update mcp_hub.person_key
set asked_at = clock_timestamp()
where server = $1
  and person = $2
  and sealed = $3
  and (
    asked_at is null
    or asked_at < clock_timestamp() - interval '30 seconds'
  )
returning true as mine;
