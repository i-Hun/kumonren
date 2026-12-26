-- The newest question of each of these turns that still takes an answer.
select distinct on (turn_id) turn_id, request_id, tool
from approvals.request
where turn_id = any($1::text[])
  and state = 'open'
  and expires_at > clock_timestamp()
order by turn_id, created_at desc;
