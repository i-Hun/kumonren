-- Triggers without any run that are of no more use to their person: removed
-- ones that still hold a text, and single times and loops that ended. A new one
-- is not taken. Run now waits for the same lock.
select t.id
from triggers.trigger t
left join triggers.conversation_loop l on l.trigger_id = t.id
where not exists (select 1 from triggers.run r where r.trigger_id = t.id)
  and case when t.removed_at is not null
    then t.prompt <> '' or t.script is not null
    else t.next_at is null and t.cron is null and t.check_kind is null
      and (l.trigger_id is null or l.terminal_reason is not null)
      and t.created_at < now() - make_interval(secs => $1::int)
  end
for update of t skip locked;
