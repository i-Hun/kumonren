-- The charge time ends a measurement; the current clock never does.
-- Encode missing timestamps as -1 since zero milliseconds is a real duration.
select
  r.request_id,
  coalesce(floor(extract(epoch from c.created_at - r.sent_at) * 1000), -1)::bigint
    as latency_or_missing,
  c.cached_input_tokens,
  c.cost_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and (r.request_id = $2 or starts_with(r.request_id, $2 || '/'))
order by r.created_at, r.request_id;
