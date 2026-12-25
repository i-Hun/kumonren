-- When a plan of this turn wants to look again, if that is still to come.
select
  to_char(look_at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as look_at
from mcp_calls.step
where turn_id = $1 and look_at > clock_timestamp()
order by look_at
limit 1;
