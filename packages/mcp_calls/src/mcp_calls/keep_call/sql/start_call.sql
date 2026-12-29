-- No row when this call was started before, or when the turn has made as many calls
-- of this tool as it may. 0 is no limit. A limit holds under `lock_turn`.
insert into mcp_calls.call (turn_id, call_id, digest, session_id, tool, address)
select $1, $2, $3, nullif($4::text, ''), $5, nullif($6::text, '')
where $7 = 0 or $7 > (
  select count(*) from mcp_calls.call
  where turn_id = $1 and tool = $5
)
on conflict do nothing
returning call_id;
