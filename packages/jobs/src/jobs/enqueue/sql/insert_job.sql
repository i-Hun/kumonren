-- Adds a job once. Nothing is returned when the key is already taken.
insert into jobs.oban_jobs (queue, worker, args, max_attempts)
values ($1, $2, jsonb_build_object('key', $3::text, 'payload', $4::text), $5)
on conflict (queue, (args ->> 'key')) do nothing
returning id;
