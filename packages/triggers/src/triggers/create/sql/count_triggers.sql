-- Those that can still start: not removed, with a time to come or events.
select count(*) as count
from triggers.trigger t left join triggers.conversation_loop l on l.trigger_id = t.id
where t.person_id = $1 and t.removed_at is null
  and (t.next_at is not null or t.check_kind is not null
    or (l.trigger_id is not null and l.terminal_reason is null));
