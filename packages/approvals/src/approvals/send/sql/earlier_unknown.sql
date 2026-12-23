-- Whether this turn has a send of this tool with no result, of another call.
select exists (
  select 1
  from approvals.send s
  join approvals.request r on r.request_id = s.request_id
  where s.turn_id = $1 and r.tool = $2 and s.request_id <> $3
    and s.result is null
) as earlier_unknown;
