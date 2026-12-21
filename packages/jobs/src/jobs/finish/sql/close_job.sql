-- Closes the job if this attempt still holds it.
update jobs.job
set state = $4, finished_at = now(), last_error = coalesce(nullif($5, ''), last_error)
where queue = $1 and job_key = $2 and attempt = $3 and state = 'open'
returning job_key;
