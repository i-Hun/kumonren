-- Serialize Run now, retries and changes to the schedule's definition.
select t.paused, t.check_kind is not null as needs_event,
  l.trigger_id is not null as is_loop
from triggers.trigger t
left join triggers.conversation_loop l on l.trigger_id = t.id
where t.id = $1 and t.person_id = $2 and t.removed_at is null
for update of t;
