-- Goes on from the next time after now: what passed while paused does not start.
-- A time of 0 is for one that waits for events.
update triggers.trigger
set paused = false, next_at = to_timestamp(nullif($3::bigint, 0)),
  next_wall = nullif($4::bigint, 0)
where id = $1 and person_id = $2 and removed_at is null
  and (next_at is not null or check_kind is not null or exists (
    select 1 from triggers.conversation_loop l
    where l.trigger_id = triggers.trigger.id and l.terminal_reason is null
  ));
