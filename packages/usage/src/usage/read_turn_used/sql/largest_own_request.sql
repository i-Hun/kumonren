-- The most that one request of the turn itself reserved. The id of such a
-- request starts with the turn; the requests that only count against its limits
-- start with another one.
select coalesce(max(maximum_micro), 0)::bigint as maximum_micro
from usage.reservation
where turn_id = $1 and starts_with(request_id, $1 || '/');
