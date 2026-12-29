-- Only a blocking call can keep the lead waiting.
select to_char(deadline at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
  as deadline
from delegation.split
where lead_turn_id = $1 and not background and closed_at is null
order by deadline
limit 1;
