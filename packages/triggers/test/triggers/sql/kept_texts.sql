-- What the database still holds of a trigger, also of a removed one. An empty
-- text stands for none.
select t.name, t.prompt, coalesce(t.script, '') as script,
  coalesce(l.stop_condition, '') as stop_condition,
  t.removed_at is not null as removed
from triggers.trigger t left join triggers.conversation_loop l on l.trigger_id = t.id
where t.id = $1;
