-- Runs that wait to be sent, the longest unseen first, with what they need.
with found as (
  select r.trigger_id, r.slot
  from triggers.run r
  where r.state = 'due'
    and not exists (
      select 1 from triggers.conversation_loop l join triggers.trigger t on t.id = l.trigger_id
      where l.trigger_id = r.trigger_id
        and (t.paused or t.removed_at is not null or l.terminal_reason is not null)
    )
  order by r.looked_at nulls first, r.planned_at
  limit 100
  for update skip locked
),
looked as (
  update triggers.run r
  set looked_at = now()
  from found
  where r.trigger_id = found.trigger_id and r.slot = found.slot
  returning r.trigger_id, r.slot, r.planned_at, r.event
)
select
  l.trigger_id,
  l.slot,
  extract(epoch from l.planned_at)::bigint as planned_at,
  extract(epoch from now() - l.planned_at)::bigint as late_seconds,
  to_char(
    l.planned_at at time zone coalesce(t.zone, 'UTC'), 'YYYY-MM-DD HH24:MI'
  ) as planned_wall,
  coalesce(t.zone, 'UTC') as zone,
  t.person_id,
  coalesce(t.team, '') as team,
  t.name,
  t.prompt,
  coalesce(t.conversation, '') as conversation,
  coalesce(l.event, '') as event,
  coalesce(t.script, '') as script,
  -- A run started by hand stays in its conversation, unless the schedule is
  -- for a thread: that was asked for.
  case when l.slot < 0 and t.destination is null then 'kept' else t.report end as report,
  coalesce(t.destination, '') as destination,
  coalesce(c.session_id, '') as loop_session_id
from looked l
join triggers.trigger t on t.id = l.trigger_id
left join triggers.conversation_loop c on c.trigger_id = l.trigger_id;
