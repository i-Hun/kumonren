-- The latest reset among these keys that is still ahead.
select
  to_char(max(until_at) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as until_at,
  (ceil(extract(epoch from max(until_at) - clock_timestamp()) * 1000))::bigint as left_ms
from models.cooldown
where quota = any($1) and until_at > clock_timestamp()
having count(*) > 0;
