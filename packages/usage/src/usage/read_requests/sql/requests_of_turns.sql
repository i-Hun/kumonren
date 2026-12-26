-- The requests that these turns paid for.
select request_id
from usage.reservation
where turn_id = any($1::text[]);
