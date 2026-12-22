-- What the turn already holds: a settled reservation counts its cost, or its
-- maximum when no charge explains it; a sent or a reserved one counts its
-- maximum. A released one counts nothing, neither money nor a request.
select
  coalesce(sum(
    case
      when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
      when r.state in ('reserved', 'sent') then r.maximum_micro
      else 0
    end
  ), 0)::bigint as used_micro,
  count(*) filter (where r.state <> 'released') as requests
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1;
