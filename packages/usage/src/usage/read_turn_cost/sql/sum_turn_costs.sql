-- What each of these turns cost: the charges of settled requests, and the
-- maximums still counted for requests whose price is not known yet. A turn
-- without requests has no row.
select
  r.turn_id,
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
where r.turn_id = any($1::text[])
group by r.turn_id;
