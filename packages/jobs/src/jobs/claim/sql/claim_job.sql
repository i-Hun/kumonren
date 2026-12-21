-- Takes the oldest free job for $2 seconds. Two workers never get the same one.
update jobs.job as job
set attempt = job.attempt + 1,
    run_at = now() + make_interval(secs => $2)
from (
  select queue, job_key
  from jobs.job
  where queue = $1 and state = 'open' and run_at <= now() and attempt < attempt_limit
  order by run_at, job_key
  limit 1
  for update skip locked
) as due
where job.queue = due.queue and job.job_key = due.job_key
returning job.job_key, job.payload, job.attempt, job.attempt_limit;
