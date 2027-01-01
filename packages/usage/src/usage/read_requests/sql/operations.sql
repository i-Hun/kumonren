-- Only reservations count, a refused one without an amount. A held amount is not
-- a known price or an answer.
select o.request_id, o.purpose, o.source, o.model,
  coalesce((array_agg(c.model_actual order by r.created_at desc, r.request_id desc)
    filter (where c.model_actual is not null))[1], '') as actual_model,
  coalesce(sum(c.cost_micro), -1)::bigint as cost_micro,
  sum(
    case
      when c.cost_micro is null and r.state <> 'released' then r.maximum_micro
      else 0
    end
  )::bigint as held_micro
from usage.model_operation o
join usage.reservation r on
  split_part(r.request_id, '/', 1) || '/' || split_part(r.request_id, '/', 2) = o.request_id
  -- A request outside a turn is billed under its own name, with its retries.
  or r.turn_id = o.request_id
left join usage.charge c on c.request_id = r.request_id
where o.scope = $1 and (r.state <> 'released' or r.sent_at is not null)
group by o.request_id
order by o.created_at desc, o.request_id desc limit 50;
