-- Budgets whose counters are not explained by their records. The aggregates
-- are subqueries, so a join never multiplies rows. A settled reservation without
-- a charge shows as settled_micro against charged_micro.
select
  b.account,
  b.period,
  b.settled_micro,
  coalesce(ch.charged_micro, 0)::bigint as charged_micro,
  b.reserved_micro,
  coalesce(hd.held_micro, 0)::bigint as held_micro
from usage.budget b
left join (
  select r.account, r.period, sum(c.cost_micro) as charged_micro
  from usage.charge c
  join usage.reservation r on r.request_id = c.request_id
  group by r.account, r.period
) ch on ch.account = b.account and ch.period = b.period
left join (
  select r.account, r.period, sum(r.maximum_micro) as held_micro
  from usage.reservation r
  where r.state in ('reserved', 'sent')
  group by r.account, r.period
) hd on hd.account = b.account and hd.period = b.period
where b.settled_micro <> coalesce((
  select sum(c.cost_micro)
  from usage.charge c
  join usage.reservation r on r.request_id = c.request_id
  where r.account = b.account and r.period = b.period and r.state = 'settled'
), 0)
  or b.reserved_micro <> coalesce(hd.held_micro, 0)
  or exists (
    select 1
    from usage.charge c
    join usage.reservation r on r.request_id = c.request_id
    where r.account = b.account and r.period = b.period and r.state <> 'settled'
  )
order by b.account, b.period;
