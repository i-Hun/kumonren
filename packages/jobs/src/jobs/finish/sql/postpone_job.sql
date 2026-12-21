-- Frees the job after $4 seconds if this attempt still holds it.
update jobs.job
set run_at = now() + make_interval(secs => $4), last_error = $5
where queue = $1 and job_key = $2 and attempt = $3 and state = 'open'
returning job_key;
