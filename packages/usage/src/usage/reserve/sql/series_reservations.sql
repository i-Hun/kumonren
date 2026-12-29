-- What became of the sends under these ids.
select request_id, route, state
from usage.reservation
where request_id = any($1::text[]);
