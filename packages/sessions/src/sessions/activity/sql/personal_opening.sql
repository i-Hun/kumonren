-- Use the immutable opening, not the latest receipt. A requeued correction
-- retains its original target; attached files make the body longer.
select m.body
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = $1 and m.personal_author = $2
  and m.personal_target_turn is null
  and m.personal_input_bytes = octet_length(m.body)
  and not m.automated and not m.turn_only
  and m.delivery <> 'cancelled' and t.undone_by is null;
