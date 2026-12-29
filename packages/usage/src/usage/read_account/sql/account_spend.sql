-- What one account spent in a period, counted as its limit counts it, and the
-- limit, if it has one.
select
  l.limit_micro,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state in ('reserved', 'sent')), 0)::bigint as held_micro
from (select $1::text as account) as a
left join usage.cap l on l.account = a.account and l.period = $2
left join usage.share s on s.account = a.account
left join usage.reservation r
  on r.request_id = s.request_id and r.period = $2
left join usage.charge c on c.request_id = r.request_id
group by l.limit_micro;
