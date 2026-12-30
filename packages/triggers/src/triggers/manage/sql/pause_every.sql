update triggers.trigger
set paused = true
where not paused and removed_at is null
  and (next_at is not null or check_kind is not null or exists (
    select 1 from triggers.conversation_loop l
    where l.trigger_id = triggers.trigger.id and l.terminal_reason is null
  ));
