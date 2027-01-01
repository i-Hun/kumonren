-- What the turn holds without one request: money and requests, counted like the
-- limits of the turn. The hub sends a refused request again as `<id>/2`, so
-- those attempts are left out too: a repeat of the request gets the same
-- numbers.
select
  coalesce(
    sum(coalesce(c.cost_micro, r.maximum_micro))
      filter (where r.state <> 'released'), 0
  )::bigint as used_micro,
  count(*) as requests
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and r.request_id <> $2
  and not starts_with(r.request_id, $2 || '/')
  and (r.state <> 'released' or r.sent_at is not null);
