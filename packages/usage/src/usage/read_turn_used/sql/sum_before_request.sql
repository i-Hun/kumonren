-- Group by the boundary so a missing reservation returns no row, unlike
-- the first reservation of a turn, which has an empty prefix.
select
  coalesce(
    sum(coalesce(c.cost_micro, r.maximum_micro))
      filter (where r.state <> 'released'), 0
  )::bigint as used_micro,
  count(r.request_id) as requests
from usage.reservation boundary
left join usage.reservation r
  on r.turn_id = boundary.turn_id
  and r.created_at < boundary.created_at
  and (r.state <> 'released' or r.sent_at is not null)
left join usage.charge c on c.request_id = r.request_id
where boundary.turn_id = $1 and boundary.request_id = $2
group by boundary.request_id;
