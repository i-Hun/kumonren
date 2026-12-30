select r.session_id, r.message_sequence
from triggers.run r
join triggers.trigger t on t.id = r.trigger_id
where r.trigger_id = $1 and t.person_id = $2 and r.slot = $3
  and r.slot < 0 and t.removed_at is null;
