-- Only a paid attempt can supply usage when the saved answer is missing.
select r.request_id, c.input_tokens, c.output_tokens
from usage.reservation r
join usage.charge c on c.request_id = r.request_id
where r.turn_id = $1
  and (r.request_id = $2 or (
    starts_with(r.request_id, $2 || '/')
    and substring(r.request_id from length($2) + 2) ~ '^[0-9]+$'
  ))
order by r.created_at, r.request_id
limit 1;
