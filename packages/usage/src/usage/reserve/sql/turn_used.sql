-- What the turn already holds: a settled reservation counts its cost, or its
-- maximum when no charge explains it; a sent or a reserved one counts its
-- maximum. A released one holds no money, and counts as a request only when it
-- was sent and its provider refused it.
select
  coalesce(sum(
    case
      when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
      when r.state in ('reserved', 'sent') then r.maximum_micro
      else 0
    end
  ), 0)::bigint as used_micro,
  count(*) filter (where r.state <> 'released' or r.sent_at is not null)
    as requests
from usage.reservation r
left join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1;
