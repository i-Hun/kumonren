-- What the reservations of each share already hold in a period, counted as in
-- turn_used: a settled one its cost, or its maximum when no charge explains it;
-- a sent or a reserved one its maximum; a released one nothing.
select
  s.account,
  coalesce(sum(
    case
      when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
      when r.state in ('reserved', 'sent') then r.maximum_micro
      else 0
    end
  ), 0)::bigint as used_micro
from usage.share s
join usage.reservation r on r.request_id = s.request_id
left join usage.charge c on c.request_id = r.request_id
where s.account = any($1::text[]) and r.period = $2
group by s.account;
