-- The payload stored earlier under this key.
select args ->> 'payload' as payload
from jobs.oban_jobs
where queue = $1 and args ->> 'key' = $2;
