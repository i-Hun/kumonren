-- Runs that were not sent yet do not start once their trigger is stopped.
update triggers.run
set state = 'refused', ended_at = now(),
  note = case when slot = $2 then $3::text else 'stopped' end
where state = 'due' and ($1 = '' or trigger_id = $1)
  -- A paused loop keeps an unsent slot. A removal still refuses it.
  and not exists (
    select 1 from triggers.conversation_loop l join triggers.trigger t on t.id = l.trigger_id
    where l.trigger_id = triggers.run.trigger_id and t.removed_at is null
  );
