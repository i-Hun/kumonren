select request_id, route, position, reason,
  coalesce(to_char(until_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'), '') as until_at
from models.route_skip
where request_id = any($1)
order by request_id, position;
