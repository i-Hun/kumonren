-- How long ago the request was sent, by the clock of the database.
select
  floor(
    extract(epoch from clock_timestamp() - coalesce(sent_at, created_at)) * 1000
  )::bigint as age_ms
from usage.reservation
where request_id = $1;
