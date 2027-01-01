-- Those of these requests whose yes was used.
select request_id
from approvals.request
where request_id = any($1::text[]) and state = 'used';
