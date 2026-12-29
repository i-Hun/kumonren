-- The answer to a call that a person allowed. Its record is elsewhere; here is what
-- the server showed.
insert into mcp_calls.call
  (turn_id, call_id, digest, session_id, tool, address, allowed_at, result)
values (
  $1, $2, $3, nullif($4::text, ''), $5, nullif($6::text, ''),
  clock_timestamp(), $7
)
on conflict do nothing;
