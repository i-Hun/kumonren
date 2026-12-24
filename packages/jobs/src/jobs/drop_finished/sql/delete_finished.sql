-- A finished job holds its key. It is deleted `$1` seconds after it ended.
delete from jobs.oban_jobs
where
  state in ('completed', 'cancelled', 'discarded')
  and coalesce(completed_at, cancelled_at, discarded_at)
  < timezone('UTC', clock_timestamp()) - make_interval(secs => $1);
