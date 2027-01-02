-- When the first of these turns looks for money again.
select to_char(until_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as until_at
from models.park
where turn_id = any($1::text[]) and for_money and until_at > clock_timestamp()
order by models.park.until_at
limit 1;
