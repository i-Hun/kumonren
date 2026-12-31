-- The triggers of a person, the newest first. An empty text stands for none, and
-- a time of 0 for nothing left to start.
select
  t.id,
  coalesce(t.team, '') as team,
  t.name,
  t.prompt,
  coalesce(t.conversation, '') as conversation,
  coalesce(t.cron, '') as cron,
  coalesce(t.zone, '') as zone,
  coalesce(extract(epoch from t.next_at)::bigint, 0) as next_at,
  t.paused,
  coalesce(t.check_kind, '') as check_kind,
  coalesce(t.check_header, '') as check_header,
  coalesce(t.script, '') as script,
  coalesce(t.only_field, '') as only_field,
  coalesce(t.only_values, '{}') as only_values,
  t.report,
  coalesce(t.definition_version, 0) as definition_version,
  coalesce(case when l.trigger_id is not null then coalesce(l.terminal_reason, 'active') end, '') as loop_status,
  coalesce(t.destination, '') as destination
from triggers.trigger t
left join triggers.conversation_loop l on l.trigger_id = t.id
where t.person_id = $1 and t.removed_at is null
  and ($2 = '' or t.id = $2)
  and ($3 = '' or t.team = $3)
order by t.created_at desc, t.id;
