-- The newest job of a queue that was attempted, and the newest error of the
-- queue, which may be of an older job.
select
  (j.args ->> 'key')::text as key,
  j.state::text as state,
  j.attempt,
  to_char(j.attempted_at, 'YYYY-MM-DD"T"HH24:MI:SS"Z"') as attempted_at,
  coalesce((
    select
      to_char(
        (e.errors[array_upper(e.errors, 1)] ->> 'at')::timestamptz
          at time zone 'UTC',
        'YYYY-MM-DD"T"HH24:MI:SS"Z" '
      ) || (e.errors[array_upper(e.errors, 1)] ->> 'error')
    from jobs.oban_jobs as e
    where e.queue = $1 and cardinality(e.errors) > 0
    order by e.id desc
    limit 1
  ), '') as last_error
from jobs.oban_jobs as j
where j.queue = $1 and j.attempt > 0
order by j.id desc
limit 1;
