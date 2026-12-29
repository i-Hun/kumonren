-- The notices of a key after a number.
select
  number,
  turn_id,
  conversation,
  team,
  task_id,
  revision,
  state,
  to_char(created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') as created_at,
  case
    when delivered_at is not null then 'delivered'
    when created_at < now() - interval '1 day' then 'missed'
    else 'pending'
  end as delivery
from webhooks.notice
where key_id = $1 and number > $2
order by number
limit 100;
