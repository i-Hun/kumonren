-- The marks of requests that nobody repeats any more.
with skips as (
  delete from models.route_skip
  where created_at < clock_timestamp() - $1::int * interval '1 second'
  returning 1
),
sends as (
  delete from models.refused_send
  where created_at < clock_timestamp() - $1::int * interval '1 second'
  returning 1
)
select (select count(*) from skips) + (select count(*) from sends) as forgotten;
