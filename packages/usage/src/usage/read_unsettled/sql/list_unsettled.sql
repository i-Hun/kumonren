-- Requests that are still running or whose outcome is unknown, oldest first.
select
  request_id,
  turn_id,
  route,
  maximum_micro,
  floor(extract(epoch from clock_timestamp() - coalesce(sent_at, created_at)))::bigint
    as age_seconds
from usage.reservation
where state = 'sent'
order by coalesce(sent_at, created_at), request_id;
