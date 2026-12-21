-- The payload stored earlier under this key.
select payload
from jobs.job
where queue = $1 and job_key = $2;
