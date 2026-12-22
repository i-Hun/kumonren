-- What one turn cost: the charges of settled requests, and the maximums still
-- counted for requests whose price is not known yet.
select
  coalesce(sum(c.cost_micro), 0)::bigint as settled_micro,
  coalesce(sum(
    case
      when r.state in ('reserved', 'sent') then r.maximum_micro
      when r.state = 'settled' and c.request_id is null then r.maximum_micro
      else 0
    end
  ), 0)::bigint as held_micro
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1;
