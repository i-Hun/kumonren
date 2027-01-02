-- The server refused this key: the next call gets a new one first. A key that is
-- being renewed stays as it is, so that its refresh token is used once.
update mcp_hub.person_key
set expires_at = clock_timestamp()
where server = $1
  and person = $2
  and uuid_send(grant_version) = $3
  and asked_at is null
returning true as expired;
