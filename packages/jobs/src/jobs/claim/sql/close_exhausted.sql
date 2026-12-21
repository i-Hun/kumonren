-- Closes jobs whose last allowed attempt ran out of its lease.
update jobs.job as job
set state = 'failed',
    finished_at = now(),
    last_error = coalesce(job.last_error, 'the lease of the last attempt ran out')
from (
  select queue, job_key
  from jobs.job
  where queue = $1 and state = 'open' and run_at <= now() and attempt >= attempt_limit
  for update skip locked
) as dead
where job.queue = dead.queue and job.job_key = dead.job_key;
