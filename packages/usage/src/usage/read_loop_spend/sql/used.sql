-- Count each attributed reservation once, regardless of its budget period.
select coalesce(sum(usage.counted_micro(r.state, r.maximum_micro, c.cost_micro)), 0)::bigint
  as used_micro
from usage.share s
join usage.reservation r on r.request_id = s.request_id
left join usage.charge c on c.request_id = r.request_id
where s.account = $1;
