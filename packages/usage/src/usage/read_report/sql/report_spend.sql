-- The sent and settled requests of the period $1, under one key each. $2 is
-- empty for all accounts, otherwise only what counts for that account. $3 says
-- what the key is: the day in UTC, the model, the turn, or else the share of
-- the request that is like $4, empty when it has none. Settled and unsettled
-- money stay apart.
select
  case $3::text
    when 'day' then to_char(r.created_at at time zone 'UTC', 'YYYY-MM-DD')
    when 'model' then coalesce(c.model_actual, r.route)
    when 'turn' then r.turn_id
    else coalesce(g.account, '')
  end as key,
  count(*) as requests,
  coalesce(sum(coalesce(c.cost_micro, r.maximum_micro))
    filter (where r.state = 'settled'), 0)::bigint as settled_micro,
  coalesce(sum(r.maximum_micro)
    filter (where r.state = 'sent'), 0)::bigint as unsettled_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
left join usage.share g on g.request_id = r.request_id and g.account like $4
where r.period = $1 and r.state in ('sent', 'settled')
  and ($2::text = '' or exists (
    select 1 from usage.share s
    where s.request_id = r.request_id and s.account = $2
  ))
group by 1
order by 1;
