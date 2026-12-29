-- As for a shared key. One that a call is renewing now stays: that call looks for
-- the bytes it has read, and a refresh token works once.
update mcp_hub.person_key
set sealed = $4
where server = $1
  and person = $2
  and sealed = $3
  and (
    asked_at is null
    or asked_at < clock_timestamp() - interval '30 seconds'
  )
returning true as done;
