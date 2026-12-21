-- Adds a job once. Nothing is returned when the key is already taken.
insert into jobs.job (queue, job_key, payload, attempt_limit)
values ($1, $2, $3, $4)
on conflict (queue, job_key) do nothing
returning job_key;
