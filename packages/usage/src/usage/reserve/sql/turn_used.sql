-- What the turn already holds: a settled reservation counts its cost, a sent or
-- a reserved one its maximum, a released one nothing.
select coalesce(sum(
  case
    when r.state = 'settled' then coalesce(c.cost_micro, 0)
    when r.state in ('reserved', 'sent') then r.maximum_micro
    else 0
  end
), 0)::bigint as used_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1;
