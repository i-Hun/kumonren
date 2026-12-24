-- No row when this call was started before.
insert into mcp_calls.call (turn_id, call_id, digest)
values ($1, $2, $3)
on conflict do nothing
returning call_id;
