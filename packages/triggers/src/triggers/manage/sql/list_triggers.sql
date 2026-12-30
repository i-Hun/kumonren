-- The triggers of a person, the newest first. An empty text stands for none, and
-- a time of 0 for nothing left to start.
select
  id,
  coalesce(team, '') as team,
  name,
  prompt,
  coalesce(conversation, '') as conversation,
  coalesce(cron, '') as cron,
  coalesce(zone, '') as zone,
  coalesce(extract(epoch from next_at)::bigint, 0) as next_at,
  paused,
  coalesce(check_kind, '') as check_kind,
  coalesce(check_header, '') as check_header,
  coalesce(script, '') as script,
  coalesce(only_field, '') as only_field,
  coalesce(only_values, '{}') as only_values,
  t.report,
  coalesce(case when l.trigger_id is not null then coalesce(l.terminal_reason, 'active') end, '') as loop_status
from triggers.trigger t
left join triggers.conversation_loop l on l.trigger_id = t.id
where t.person_id = $1 and t.removed_at is null
  and ($2 = '' or t.id = $2)
  and ($3 = '' or t.team = $3)
order by created_at desc, id;
