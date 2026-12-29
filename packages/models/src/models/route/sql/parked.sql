select to_char(until_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as until_at
from models.park
where turn_id = $1 and until_at > clock_timestamp();
