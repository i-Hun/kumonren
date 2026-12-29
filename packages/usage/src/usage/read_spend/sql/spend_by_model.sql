-- The model is the one that the charge names, else the route that was asked.
select
  coalesce(c.model_actual, r.route) as key,
  count(*) as requests,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state = 'sent'), 0)::bigint as unsettled_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.state in ('sent', 'settled')
group by 1
order by 1;
