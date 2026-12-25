-- The limits of these accounts in a period and what is used of each, counted as
-- in share_used of a reservation.
select
  l.account,
  l.limit_micro,
  coalesce(sum(
    case
      when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
      when r.state in ('reserved', 'sent') then r.maximum_micro
      else 0
    end
  ), 0)::bigint as used_micro
from usage.cap l
left join usage.share s on s.account = l.account
left join usage.reservation r
  on r.request_id = s.request_id and r.period = l.period
left join usage.charge c on c.request_id = r.request_id
where l.account = any($1::text[]) and l.period = $2
group by l.account, l.limit_micro;
