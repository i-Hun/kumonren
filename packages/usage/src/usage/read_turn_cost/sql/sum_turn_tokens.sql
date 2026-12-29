-- What the requests that each of the turns $1 made have used: the tokens that
-- the provider reported, the model that answered last, whether a request has no
-- report, and the cost, counted like sum_turn_costs.sql. $2 are the turns that
-- may have paid. A request id starts with the turn that made it, except image
-- and consultation ids, which count for the paying turn. A turn without requests
-- has no row.
with request as (
  select
    case
      when starts_with(r.request_id, 'image-')
        or starts_with(r.request_id, 'consult/') then r.turn_id
      else split_part(r.request_id, '/', 1)
    end as turn_id,
    r.request_id,
    r.state,
    r.maximum_micro,
    r.created_at,
    c.request_id as charged,
    c.input_tokens,
    c.output_tokens,
    c.cost_micro,
    c.model_actual
  from usage.reservation r
  left join usage.charge c on c.request_id = r.request_id
  where r.turn_id = any($2::text[])
)
select
  coalesce(turn_id, '') as turn_id,
  coalesce(sum(input_tokens), -1)::bigint as input_tokens,
  coalesce(sum(output_tokens), -1)::bigint as output_tokens,
  coalesce((array_agg(model_actual order by created_at desc, request_id desc)
    filter (where model_actual is not null))[1], '') as model,
  bool_or(charged is null) as incomplete,
  (coalesce(sum(cost_micro), 0) + coalesce(sum(
    case
      when state in ('reserved', 'sent') then maximum_micro
      when state = 'settled' and charged is null then maximum_micro
      else 0
    end
  ), 0))::bigint as cost_micro
from request
where turn_id = any($1::text[]) and state <> 'released'
group by turn_id;
