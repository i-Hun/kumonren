-- Shares whose total is not what their reservations count: a settled one its
-- cost, or its maximum when no charge explains it; a sent or a reserved one its
-- maximum; a released one nothing. A missing total is zero.
select
  d.account,
  d.period,
  d.used_micro,
  d.counted_micro
from (
  select
    coalesce(t.account, h.account) as account,
    coalesce(t.period, h.period) as period,
    coalesce(t.used_micro, 0)::bigint as used_micro,
    coalesce(h.counted_micro, 0)::bigint as counted_micro
  from usage.share_total t
  full join (
    select
      s.account,
      r.period,
      sum(
        case
          when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
          when r.state in ('reserved', 'sent') then r.maximum_micro
          else 0
        end
      ) as counted_micro
    from usage.share s
    join usage.reservation r on r.request_id = s.request_id
    left join usage.charge c on c.request_id = r.request_id
    group by s.account, r.period
  ) h on h.account = t.account and h.period = t.period
) d
where d.used_micro <> d.counted_micro
order by d.account, d.period;
