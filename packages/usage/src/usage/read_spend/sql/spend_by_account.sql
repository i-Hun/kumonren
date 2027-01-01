-- A request counts once for each of its shares. Released and never-sent ones
-- are not spend. Settled and unsettled money stay apart. The share of the
-- installation only counts toward its limit and is not one more who pays.
select
  coalesce(s.account, 'not recorded') as key,
  count(*) as requests,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state = 'sent'), 0)::bigint as unsettled_micro
from usage.reservation r
left join usage.share s on s.request_id = r.request_id
  and s.account not like 'loop/%' and s.account <> 'installation'
left join usage.charge c on c.request_id = r.request_id
where r.state in ('sent', 'settled')
group by 1
order by 1;
