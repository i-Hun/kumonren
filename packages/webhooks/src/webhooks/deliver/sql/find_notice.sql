-- A notice with its address, and whether it may be sent now. The database keeps
-- the time, for all hubs the same.
select
  n.turn_id,
  n.conversation,
  n.team,
  n.task_id,
  n.revision,
  n.state,
  to_char(n.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') as created_at,
  a.url,
  a.salt,
  extract(epoch from now())::bigint as sent_at,
  case
    when n.delivered_at is not null then 'delivered'
    when n.created_at < now() - interval '1 day' then 'missed'
    when a.url is null or a.paused_until > now() then 'held'
    else 'due'
  end as standing
from webhooks.notice n
join webhooks.address a on a.key_id = n.key_id
where n.key_id = $1 and n.number = $2;
